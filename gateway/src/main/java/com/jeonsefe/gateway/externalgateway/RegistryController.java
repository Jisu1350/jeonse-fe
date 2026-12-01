package com.jeonsefe.gateway.externalgateway;

import java.util.Map;

import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

import com.jeonsefe.was.entity.Verdict;

/** 지시서 5-5. POST /gateway/registry {"applicationId", "receiptNo"} → {"verdict": "PASS"|"FAIL"|"WAITING"} */
@RestController
public class RegistryController {

    private final CircuitBreaker circuitBreaker;

    public RegistryController(CircuitBreaker circuitBreaker) {
        this.circuitBreaker = circuitBreaker;
    }

    /** 3장 표의 메서드 */
    public Verdict check(Long applicationId, int receiptNo) {
        return circuitBreaker.request(applicationId, receiptNo);
    }

    /** HTTP 연결용 (public 아님, WAS의 InternalController와 같은 방식) */
    @PostMapping("/gateway/registry")
    Map<String, Object> handleCheck(@RequestBody Map<String, Object> body) {
        Long applicationId = Long.valueOf(body.get("applicationId").toString());
        int receiptNo = Integer.parseInt(body.get("receiptNo").toString());
        return Map.of("verdict", check(applicationId, receiptNo).name());
    }
}
