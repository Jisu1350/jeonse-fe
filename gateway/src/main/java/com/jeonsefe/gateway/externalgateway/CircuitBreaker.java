package com.jeonsefe.gateway.externalgateway;

import java.net.InetAddress;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.Map;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.http.client.reactive.ReactorClientHttpConnector;
import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.client.WebClient;

import com.jeonsefe.was.dataaccessor.PendingRequestDao;
import com.jeonsefe.was.entity.PendingRequest;
import com.jeonsefe.was.entity.Verdict;

import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import reactor.core.publisher.Mono;
import reactor.core.scheduler.Schedulers;
import reactor.netty.http.client.HttpClient;
import reactor.netty.resources.ConnectionProvider;

/**
 * 지시서 5-5 (세트 2, F3). 등기부 업체 앞의 차단기.
 * - request: 닫힘이고 보류가 없으면 바로 호출, 아니면 보류(WAITING)
 * - record : 최근 window-size개 중 failure-threshold개 실패면 열림 (EVENT BREAKER_OPEN)
 * - probe  : 열린 동안 맨 앞 보류 1건으로 시험 호출, 성공하면 닫힘 (EVENT BREAKER_CLOSED)
 * - drain  : 닫힘이면 보류를 앞에서부터 초당 rate-per-sec로 비동기 전송
 * 등기부로 가는 모든 호출(직접, probe, drain)은 같은 토큰 버킷을 쓴다.
 */
@Service
public class CircuitBreaker {

    private static final Logger log = LoggerFactory.getLogger(CircuitBreaker.class);
    private static final ParameterizedTypeReference<Map<String, Object>> JSON =
            new ParameterizedTypeReference<>() {};
    /** 지시서 5-5: 보류가 없으면 100ms 쉬고 다시 */
    private static final long IDLE_MS = 100;
    /** 지시서 5-5: 결과를 WAS에 전달하다 실패하면 3번까지 재시도 */
    private static final int DELIVER_RETRY = 3;

    private final PendingRequestDao pendingRequestDao;
    private final WebClient registryClient;
    private final WebClient wasClient;
    private final String registryUrl;
    private final String internalLb;
    private final Duration registryTimeout;
    private final long tokenIntervalNanos;
    private final int windowSize;
    private final int failureThreshold;
    private final long probeIntervalMs;
    private final long probeSlowdownAfterMs;
    private final long probeIntervalSlowMs;
    private final String server = hostname();

    private volatile BreakerState state = BreakerState.CLOSED;
    private volatile long openedAt;
    private volatile long lastProbeAt;
    private volatile boolean running = true;

    /** 최근 결과 (true = 성공) */
    private final Deque<Boolean> window = new ArrayDeque<>();
    private int windowFailures;

    /** 토큰 버킷: 다음 토큰을 쓸 수 있는 시각 (nanoTime) */
    private final Object bucketLock = new Object();
    private long nextTokenAt = System.nanoTime();

    public CircuitBreaker(PendingRequestDao pendingRequestDao,
                          WebClient.Builder webClientBuilder,
                          @Value("${registry.url}") String registryUrl,
                          @Value("${internal-lb}") String internalLb,
                          @Value("${registry.rate-per-sec}") int ratePerSec,
                          @Value("${registry.timeout-ms}") long registryTimeoutMs,
                          @Value("${breaker.window-size}") int windowSize,
                          @Value("${breaker.failure-threshold}") int failureThreshold,
                          @Value("${breaker.probe-interval-ms}") long probeIntervalMs,
                          @Value("${breaker.probe-slowdown-after-ms}") long probeSlowdownAfterMs,
                          @Value("${breaker.probe-interval-slow-ms}") long probeIntervalSlowMs) {
        this.pendingRequestDao = pendingRequestDao;
        this.registryUrl = registryUrl;
        this.internalLb = internalLb;
        this.registryTimeout = Duration.ofMillis(registryTimeoutMs);
        this.tokenIntervalNanos = 1_000_000_000L / Math.max(1, ratePerSec);
        this.windowSize = windowSize;
        this.failureThreshold = failureThreshold;
        this.probeIntervalMs = probeIntervalMs;
        this.probeSlowdownAfterMs = probeSlowdownAfterMs;
        this.probeIntervalSlowMs = probeIntervalSlowMs;

        // drain은 응답(40~60초)을 기다리는 동안 계속 보내므로 동시에 열린 연결이 많다.
        // 최대 동시 호출 = 초당 한도 × 타임아웃(초). 기본 연결 풀(500개, 대기 45초)로는 모자라 대기 시간 초과가 실패로 잡힘.
        int maxInFlight = (int) Math.max(1, ratePerSec * Math.max(1, registryTimeoutMs / 1000));
        ConnectionProvider pool = ConnectionProvider.builder("registry")
                .maxConnections(maxInFlight)
                .pendingAcquireMaxCount(-1)
                .build();
        this.registryClient = webClientBuilder.clone()
                .clientConnector(new ReactorClientHttpConnector(HttpClient.create(pool)))
                .build();
        this.wasClient = webClientBuilder.clone().build();
    }

    // ───────────── 3장 표의 메서드 ─────────────

    public Verdict request(Long applicationId, int receiptNo) {
        // F3: 열렸거나 보류가 남아 있으면 새 요청도 뒤에 선다 (모든 매물)
        if (state == BreakerState.OPEN || pendingRequestDao.countWaiting() > 0) {
            pendingRequestDao.enqueue(applicationId, receiptNo);
            return Verdict.WAITING;
        }
        takeToken();
        Verdict v = callBlocking(applicationId, null, receiptNo);
        record(v != null);
        if (v != null) {
            return v;
        }
        pendingRequestDao.enqueue(applicationId, receiptNo);
        return Verdict.WAITING;
    }

    public void record(boolean success) {
        boolean opened = false;
        synchronized (window) {
            window.addLast(success);
            if (!success) {
                windowFailures++;
            }
            while (window.size() > windowSize) {
                if (!window.removeFirst()) {
                    windowFailures--;
                }
            }
            if (state == BreakerState.CLOSED && windowFailures >= failureThreshold) {
                state = BreakerState.OPEN;
                openedAt = System.currentTimeMillis();
                lastProbeAt = openedAt;
                opened = true;
                log.info("EVENT BREAKER_OPEN at={} server={} failures={} window={}",
                        openedAt, server, windowFailures, window.size());
                clearWindow();
            }
        }
        if (opened) {
            log.info("차단기 열림: 보류 {}건", pendingRequestDao.countWaiting());
        }
    }

    public boolean probe() {
        if (pendingRequestDao.peekFirst() == null) {
            return false;                       // 시험 호출할 보류 건이 없음 (다음 요청이 보류되면 그걸로)
        }
        PendingRequest req = pendingRequestDao.takeNext();
        if (req == null) {
            return false;
        }
        takeToken();
        Verdict v = callBlocking(req.getApplicationId(), req.getListingId(), req.getReceiptNo());
        if (v == null) {
            pendingRequestDao.putBack(req.getRequestId());
            log.info("시험 호출 실패 request={} app={}", req.getRequestId(), req.getApplicationId());
            return false;
        }
        pendingRequestDao.markDone(req.getRequestId());
        synchronized (window) {
            state = BreakerState.CLOSED;
            clearWindow();
            log.info("EVENT BREAKER_CLOSED at={} server={} app={} listing={} openMs={}",
                    System.currentTimeMillis(), server, req.getApplicationId(), req.getListingId(),
                    System.currentTimeMillis() - openedAt);
        }
        deliver(req.getApplicationId(), v);
        return true;
    }

    public void drain() {
        while (running && state == BreakerState.CLOSED) {
            PendingRequest req = pendingRequestDao.takeNext();
            if (req == null) {
                sleep(IDLE_MS);
                continue;
            }
            takeToken();
            if (state != BreakerState.CLOSED) {     // 토큰을 기다리는 사이 열렸으면 돌려놓고 멈춤
                pendingRequestDao.putBack(req.getRequestId());
                return;
            }
            callAsync(req.getApplicationId(), req.getListingId(), req.getReceiptNo())
                    .publishOn(Schedulers.boundedElastic())
                    .subscribe(
                            v -> {
                                pendingRequestDao.markDone(req.getRequestId());
                                record(true);
                                deliver(req.getApplicationId(), v);
                            },
                            e -> {
                                pendingRequestDao.putBack(req.getRequestId());   // 원래 자리
                                record(false);
                            });
        }
    }

    // ───────────── 내부 (private) ─────────────

    @PostConstruct
    private void start() {
        Thread drainer = new Thread(this::drainLoop, "breaker-drain");
        drainer.setDaemon(true);
        drainer.start();
        Thread prober = new Thread(this::probeLoop, "breaker-probe");
        prober.setDaemon(true);
        prober.start();
        log.info("CircuitBreaker 시작: registry={} internalLb={} state={}", registryUrl, internalLb, state);
    }

    @PreDestroy
    private void stop() {
        running = false;
    }

    /** 닫힘이면 drain, 열림이면 기다림 */
    private void drainLoop() {
        while (running) {
            try {
                if (state == BreakerState.CLOSED) {
                    drain();
                } else {
                    sleep(IDLE_MS);
                }
            } catch (RuntimeException e) {
                log.warn("drain 오류: {}", e.toString());
                sleep(IDLE_MS);
            }
        }
    }

    /** 열린 동안: 열린 지 probe-slowdown-after-ms 전에는 probe-interval-ms, 그 뒤에는 probe-interval-slow-ms마다 */
    private void probeLoop() {
        while (running) {
            try {
                if (state == BreakerState.OPEN) {
                    long now = System.currentTimeMillis();
                    long interval = (now - openedAt) < probeSlowdownAfterMs ? probeIntervalMs : probeIntervalSlowMs;
                    if (now - lastProbeAt >= interval) {
                        lastProbeAt = now;
                        probe();
                    }
                }
            } catch (RuntimeException e) {
                log.warn("probe 오류: {}", e.toString());
            }
            sleep(IDLE_MS);
        }
    }

    /** 성공이면 PASS/FAIL, 실패(오류·타임아웃·503·429 등)면 null */
    private Verdict callBlocking(Long applicationId, Long listingId, int receiptNo) {
        try {
            return callAsync(applicationId, listingId, receiptNo).block();
        } catch (RuntimeException e) {
            log.info("등기부 호출 실패 app={} : {}", applicationId, e.toString());
            return null;
        }
    }

    private Mono<Verdict> callAsync(Long applicationId, Long listingId, int receiptNo) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("applicationId", applicationId);
        if (listingId != null) {
            body.put("listingId", listingId);
        }
        body.put("receiptNo", receiptNo);
        return registryClient.post().uri(registryUrl)
                .bodyValue(body)
                .retrieve()
                .bodyToMono(JSON)
                .timeout(registryTimeout)
                .flatMap(res -> {
                    String v = String.valueOf(res.get("verdict"));
                    if ("PASS".equals(v)) {
                        return Mono.just(Verdict.PASS);
                    }
                    if ("FAIL".equals(v)) {
                        return Mono.just(Verdict.FAIL);
                    }
                    return Mono.error(new IllegalStateException("알 수 없는 응답: " + res));
                });
    }

    /** 보류 건 결과를 WAS에 전달: POST {internal-lb}/internal/registry-results, 실패하면 3번까지 재시도 */
    private void deliver(Long applicationId, Verdict verdict) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("applicationId", applicationId);
        body.put("verdict", verdict.name());
        for (int attempt = 0; attempt <= DELIVER_RETRY; attempt++) {
            try {
                wasClient.post().uri(internalLb + "/internal/registry-results")
                        .bodyValue(body)
                        .retrieve()
                        .toBodilessEntity()
                        .timeout(registryTimeout)
                        .block();
                return;
            } catch (RuntimeException e) {
                log.info("등기부 결과 전달 실패 app={} attempt={} : {}", applicationId, attempt + 1, e.toString());
            }
        }
        log.warn("등기부 결과 전달 포기 app={} verdict={}", applicationId, verdict);
    }

    /** 토큰 1개 얻기 (초당 rate-per-sec, 몰아서 보내지 않고 고르게) */
    private void takeToken() {
        long waitNanos;
        synchronized (bucketLock) {
            long now = System.nanoTime();
            long slot = Math.max(now, nextTokenAt);
            nextTokenAt = slot + tokenIntervalNanos;
            waitNanos = slot - now;
        }
        if (waitNanos > 0) {
            sleep(waitNanos / 1_000_000L);
        }
    }

    private void clearWindow() {
        window.clear();
        windowFailures = 0;
    }

    private static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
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
