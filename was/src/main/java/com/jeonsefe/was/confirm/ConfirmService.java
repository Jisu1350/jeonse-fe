package com.jeonsefe.was.confirm;

import java.io.InputStream;
import java.net.InetAddress;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.yaml.snakeyaml.Yaml;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.dataaccessor.ListingDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Listing;
import com.jeonsefe.was.entity.Verdict;
import com.jeonsefe.was.notify.NotificationService;
import com.jeonsefe.was.verify.VerificationStarter;

/**
 * 지시서 5-3 (세트 1, F1, F4). 상태를 메모리에 두지 않는다 → WAS 3대 어디서 처리해도 같음.
 * 같은 판정이 두 번 와도 결과가 같다 (조건부 갱신이 보장).
 */
@Service
public class ConfirmService {

    private static final Logger log = LoggerFactory.getLogger(ConfirmService.class);

    private final ListingDao listingDao;
    private final ApplicationDao applicationDao;
    private final VerificationStarter verificationStarter;
    private final NotificationService notificationService;
    private final int continueMax;
    private final String configPath;
    private final long reloadIntervalMs;
    private final String server = hostname();

    private volatile Map<Object, Object> cachedRequired;
    private volatile long cachedAt = 0L;

    public ConfirmService(ListingDao listingDao,
                          ApplicationDao applicationDao,
                          VerificationStarter verificationStarter,
                          NotificationService notificationService,
                          @Value("${confirm.continue-max}") int continueMax,
                          @Value("${config.path}") String configPath,
                          @Value("${config.reload-interval-ms}") long reloadIntervalMs) {
        this.listingDao = listingDao;
        this.applicationDao = applicationDao;
        this.verificationStarter = verificationStarter;
        this.notificationService = notificationService;
        this.continueMax = continueMax;
        this.configPath = configPath;
        this.reloadIntervalMs = reloadIntervalMs;
    }

    /** 판정 받기. 판정 값은 이미 DB에 저장돼 있으므로(판정 먼저 저장) DB 값을 기준으로 처리한다. */
    public void onVerdict(Long applicationId, Verdict verdict) {
        Application app = applicationDao.findById(applicationId);
        if (app == null) {
            log.warn("onVerdict: 신청 없음 app={}", applicationId);
            return;
        }
        process(applicationId);
        continueFrom(app.getListingId());
        event("CONFIRM_DONE", applicationId, app.getListingId(), "verdict=" + verdict);
    }

    /** 규칙 3: 이어서 처리 (최대 confirm.continue-max 번) */
    public void continueFrom(Long listingId) {
        for (int i = 0; i < continueMax; i++) {
            Listing listing = listingDao.findById(listingId);
            if (listing == null || listing.getConfirmedApplicationId() != null) {
                return;
            }
            Application next = applicationDao.findByTurn(listingId, listing.getCurrentTurn());
            if (next == null || next.getVerdict() == Verdict.WAITING || next.getVerdict() == Verdict.IN_PROGRESS) {
                return;
            }
            process(next.getApplicationId());
        }
    }

    private void process(Long applicationId) {
        Application app = applicationDao.findById(applicationId);
        if (app == null) {
            return;
        }
        if (app.getVerdict() == Verdict.PASS) {
            if (!policyHasVersion(app.getPolicyVersion())) {
                log.warn("policy.yaml에 정책 버전 {}이 없음 app={} → 확정하지 않음", app.getPolicyVersion(), applicationId);
                return;
            }
            int rows = listingDao.confirmIfTurn(app.getListingId(), app.getReceiptNo(), applicationId);
            if (rows == 1) {
                notificationService.send(applicationId, "CONFIRMED");
                verificationStarter.cancelUnsent(app.getListingId());
                event("CONFIRMED", applicationId, app.getListingId(), "turn=" + app.getReceiptNo());
            }
        } else if (app.getVerdict() == Verdict.FAIL) {
            int rows = listingDao.passTurn(app.getListingId(), app.getReceiptNo());
            if (rows == 1) {
                notificationService.send(applicationId, "FAILED");
                verificationStarter.onTurnPassed(app.getListingId(), app.getReceiptNo() + 1);
                event("TURN_PASSED", applicationId, app.getListingId(), "turn=" + app.getReceiptNo());
            }
        }
    }

    /** policy.yaml의 required에 이 버전이 있는가 (버전별 필수 검증 목록) */
    @SuppressWarnings("unchecked")
    private boolean policyHasVersion(int version) {
        long now = System.currentTimeMillis();
        if (cachedRequired == null || now - cachedAt >= reloadIntervalMs) {
            try (InputStream in = Files.newInputStream(Path.of(configPath, "policy.yaml"))) {
                Map<String, Object> policy = new Yaml().load(in);
                cachedRequired = (Map<Object, Object>) policy.get("required");
                cachedAt = now;
            } catch (Exception e) {
                log.warn("policy.yaml 읽기 실패 : {}", e.toString());
                if (cachedRequired == null) {
                    return false;
                }
            }
        }
        Map<Object, Object> required = cachedRequired;
        return required != null && (required.containsKey(version) || required.containsKey(String.valueOf(version)));
    }

    private void event(String type, Long applicationId, Long listingId, String extra) {
        log.info("EVENT {} at={} server={} app={} listing={} {}",
                type, System.currentTimeMillis(), server, applicationId, listingId, extra);
    }

    private static String hostname() {
        String h = System.getenv("HOSTNAME");
        if (h != null && !h.isBlank()) {
            return h;
        }
        try {
            return InetAddress.getLocalHost().getHostName();
        } catch (Exception e) {
            return "unknown";
        }
    }
}
