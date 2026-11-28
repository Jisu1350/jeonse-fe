package com.jeonsefe.was.apply;

import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import org.yaml.snakeyaml.Yaml;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.dataaccessor.ReceiptCounterDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Verdict;
import com.jeonsefe.was.verify.VerificationStarter;

@Service
public class ApplyService {

    private static final Logger log = LoggerFactory.getLogger(ApplyService.class);

    private final ReceiptCounterDao receiptCounterDao;
    private final ApplicationDao applicationDao;
    private final VerificationStarter verificationStarter;
    private final String configPath;
    private final long reloadIntervalMs;

    // policy.yaml currentVersion 캐시 (지시서 3-9: 10초 캐시 = config.reload-interval-ms)
    private volatile int cachedVersion = -1;
    private volatile long cachedAt = 0L;

    public ApplyService(ReceiptCounterDao receiptCounterDao,
                        ApplicationDao applicationDao,
                        VerificationStarter verificationStarter,
                        @Value("${config.path}") String configPath,
                        @Value("${config.reload-interval-ms}") long reloadIntervalMs) {
        this.receiptCounterDao = receiptCounterDao;
        this.applicationDao = applicationDao;
        this.verificationStarter = verificationStarter;
        this.configPath = configPath;
        this.reloadIntervalMs = reloadIntervalMs;
    }

    /** 지시서 5-1. 실패하면 전체 롤백(번호도 취소). 커밋 후 onApplied. */
    @Transactional
    public Application issueReceiptNo(Long listingId, Long userId) {
        int receiptNo = receiptCounterDao.increment(listingId);
        int policyVersion = currentPolicyVersion();
        Application app = new Application(listingId, userId, receiptNo, policyVersion, Verdict.WAITING);
        applicationDao.insert(app);

        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                try {
                    verificationStarter.onApplied(listingId, receiptNo);
                } catch (RuntimeException e) {
                    // 신청은 이미 커밋됨. 검증 시작은 차례가 넘어올 때 onTurnPassed가 다시 시도한다.
                    log.warn("onApplied 실패 listing={} receipt={} : {}", listingId, receiptNo, e.toString());
                }
            }
        });
        return app;
    }

    private int currentPolicyVersion() {
        long now = System.currentTimeMillis();
        if (cachedVersion > 0 && now - cachedAt < reloadIntervalMs) {
            return cachedVersion;
        }
        try (InputStream in = Files.newInputStream(Path.of(configPath, "policy.yaml"))) {
            Map<String, Object> policy = new Yaml().load(in);
            cachedVersion = Integer.parseInt(policy.get("currentVersion").toString());
            cachedAt = now;
        } catch (Exception e) {
            if (cachedVersion <= 0) {
                throw new IllegalStateException("policy.yaml을 읽을 수 없음: " + e, e);
            }
            log.warn("policy.yaml 읽기 실패, 이전 값 {} 사용 : {}", cachedVersion, e.toString());
        }
        return cachedVersion;
    }
}
