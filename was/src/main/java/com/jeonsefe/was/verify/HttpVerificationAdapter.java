package com.jeonsefe.was.verify;

import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.client.WebClient;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Verdict;

/** 지시서 5-2: 외부 검증 업체(또는 등기부 → External Gateway) 1단계 호출 */
@Service
public class HttpVerificationAdapter {

    private static final Logger log = LoggerFactory.getLogger(HttpVerificationAdapter.class);
    private static final ParameterizedTypeReference<Map<String, Object>> JSON =
            new ParameterizedTypeReference<>() { };

    private final ApplicationDao applicationDao;
    private final WebClient webClient;
    private final Duration timeout;

    public HttpVerificationAdapter(ApplicationDao applicationDao,
                                   WebClient.Builder webClientBuilder,
                                   @Value("${adapter.timeout-ms}") long timeoutMs) {
        this.applicationDao = applicationDao;
        this.webClient = webClientBuilder.build();
        this.timeout = Duration.ofMillis(timeoutMs);
    }

    /** PASS / FAIL, 등기부가 보류되면 WAITING. 오류(타임아웃 등)는 1번 재시도 후 FAIL. */
    public Verdict call(ValidatorStep step, Long applicationId) {
        Application app = applicationDao.findById(applicationId);
        if (app == null) {
            return Verdict.FAIL;
        }
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("applicationId", app.getApplicationId());
        body.put("listingId", app.getListingId());
        body.put("userId", app.getUserId());
        body.put("receiptNo", app.getReceiptNo());

        RuntimeException last = null;
        for (int attempt = 1; attempt <= 2; attempt++) {     // 처음 1번 + 재시도 1번 (지시서 5-2 고정 규칙)
            try {
                Map<String, Object> res = webClient.post().uri(step.getUrl())
                        .bodyValue(body)
                        .retrieve()
                        .bodyToMono(JSON)
                        .timeout(timeout)
                        .block();
                return judge(step, res);
            } catch (RuntimeException e) {
                last = e;
            }
        }
        log.info("검증 호출 오류 → FAIL step={} app={} : {}", step.getName(), applicationId,
                last == null ? "" : last.toString());
        return Verdict.FAIL;
    }

    private Verdict judge(ValidatorStep step, Map<String, Object> res) {
        if (res == null) {
            return Verdict.FAIL;
        }
        if ("WAITING".equals(String.valueOf(res.get("verdict")))) {
            return Verdict.WAITING;
        }
        String[] rule = step.getPassRule().split("==");
        String field = rule[0].trim();
        String expected = rule[1].trim();
        return expected.equals(String.valueOf(res.get(field))) ? Verdict.PASS : Verdict.FAIL;
    }
}
