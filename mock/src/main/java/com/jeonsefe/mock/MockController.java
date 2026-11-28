package com.jeonsefe.mock;

import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import reactor.core.publisher.Mono;

/**
 * 지시서 9장. 지연은 Mono.delay(비동기) → 스레드를 잡지 않아 동시 요청 수천 건도 버팀.
 * 기본값: 지연 40~60초, 탈락 0, 장애 없음.
 */
@RestController
public class MockController {

    private static final Logger log = LoggerFactory.getLogger(MockController.class);

    private static final long DEFAULT_MIN_MS = 40_000;
    private static final long DEFAULT_MAX_MS = 60_000;
    private static final int DEFAULT_REGISTRY_RATE_PER_SEC = 10;   // 등기부 업체 한도 (초과 시 429)

    private volatile long minMs = DEFAULT_MIN_MS;
    private volatile long maxMs = DEFAULT_MAX_MS;
    private volatile double failRate = 0.0;
    private volatile long failListing = -1;
    private volatile int failUpTo = 0;
    private volatile boolean registryDown = false;
    private volatile double registryErrorRate = 0.0;
    private volatile int registryRatePerSec = DEFAULT_REGISTRY_RATE_PER_SEC;

    private final AtomicLong rateSecond = new AtomicLong();
    private final AtomicInteger rateCount = new AtomicInteger();
    private final AtomicInteger total429 = new AtomicInteger();

    // ───────────── 업체 ─────────────

    @PostMapping("/registry/check")
    public Mono<ResponseEntity<Map<String, Object>>> registry(@RequestBody Map<String, Object> body) {
        if (registryDown) {
            return Mono.just(ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(Map.of("error", "down")));
        }
        if (!takeRateSlot()) {
            total429.incrementAndGet();
            return Mono.just(ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS).body(Map.of("error", "rate")));
        }
        if (registryErrorRate > 0 && ThreadLocalRandom.current().nextDouble() < registryErrorRate) {
            return Mono.just(ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(Map.of("error", "random")));
        }
        boolean fail = shouldFail(body);
        return delayed(Map.of("verdict", fail ? "FAIL" : "PASS"));
    }

    @PostMapping("/verify/{kind}")
    public Mono<ResponseEntity<Map<String, Object>>> verify(@PathVariable String kind,
                                                            @RequestBody Map<String, Object> body) {
        // kind: landlord-tax, insurance, identity, building-violation
        boolean fail = shouldFail(body);
        return delayed(Map.of("result", fail ? "NG" : "OK"));
    }

    // ───────────── 관리 ─────────────

    @PostMapping("/admin/registry/down")
    public Map<String, Object> down() {
        registryDown = true;
        return status();
    }

    @PostMapping("/admin/registry/up")
    public Map<String, Object> up(@RequestParam(defaultValue = "0") double errorRate) {
        registryDown = false;
        registryErrorRate = errorRate;
        return status();
    }

    /**
     * (지시서 9장에 없는 추가) 등기부 초당 한도 바꾸기.
     * 오늘은 gateway(토큰 버킷) 없이 WAS가 Mock 등기부를 바로 부르므로, QAS1처럼 등기부와 상관없는 시험에서는
     * 한도를 크게 올려야 429 탈락이 쏟아지지 않는다. 예: /admin/registry/rate?perSec=1000
     */
    @PostMapping("/admin/registry/rate")
    public Map<String, Object> registryRate(@RequestParam int perSec) {
        registryRatePerSec = Math.max(1, perSec);
        return status();
    }

    @PostMapping("/admin/latency")
    public Map<String, Object> latency(@RequestParam long min, @RequestParam long max) {
        minMs = Math.max(0, min);
        maxMs = Math.max(minMs, max);
        return status();
    }

    @PostMapping("/admin/fail")
    public Map<String, Object> fail(@RequestParam long listing, @RequestParam int upTo) {
        failListing = listing;
        failUpTo = upTo;
        return status();
    }

    @PostMapping("/admin/fail-rate")
    public Map<String, Object> failRate(@RequestParam double value) {
        failRate = value;
        return status();
    }

    @PostMapping("/admin/reset")
    public Map<String, Object> reset() {
        minMs = DEFAULT_MIN_MS;
        maxMs = DEFAULT_MAX_MS;
        failRate = 0.0;
        failListing = -1;
        failUpTo = 0;
        registryDown = false;
        registryErrorRate = 0.0;
        registryRatePerSec = DEFAULT_REGISTRY_RATE_PER_SEC;
        total429.set(0);
        return status();
    }

    /** 지금 설정 보기 (편의용) */
    @GetMapping("/admin/status")
    public Map<String, Object> status() {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("latencyMinMs", minMs);
        m.put("latencyMaxMs", maxMs);
        m.put("failRate", failRate);
        m.put("failListing", failListing);
        m.put("failUpTo", failUpTo);
        m.put("registryDown", registryDown);
        m.put("registryErrorRate", registryErrorRate);
        m.put("registryRatePerSec", registryRatePerSec);
        m.put("registry429Total", total429.get());
        log.info("mock status {}", m);
        return m;
    }

    // ───────────── 내부 ─────────────

    private Mono<ResponseEntity<Map<String, Object>>> delayed(Map<String, Object> result) {
        long lo = minMs;
        long hi = maxMs;
        long wait = hi > lo ? ThreadLocalRandom.current().nextLong(lo, hi + 1) : lo;
        return Mono.delay(Duration.ofMillis(wait)).map(x -> ResponseEntity.ok(result));
    }

    private boolean shouldFail(Map<String, Object> body) {
        Object listing = body.get("listingId");
        Object receipt = body.get("receiptNo");
        if (listing != null && receipt != null && failListing >= 0) {
            try {
                if (Long.parseLong(listing.toString()) == failListing
                        && Integer.parseInt(receipt.toString()) <= failUpTo) {
                    return true;
                }
            } catch (NumberFormatException ignored) {
                // 무시
            }
        }
        return failRate > 0 && ThreadLocalRandom.current().nextDouble() < failRate;
    }

    /** 1초 단위 창에서 초당 registryRatePerSec회까지 */
    private synchronized boolean takeRateSlot() {
        long sec = System.currentTimeMillis() / 1000;
        if (rateSecond.get() != sec) {
            rateSecond.set(sec);
            rateCount.set(0);
        }
        return rateCount.incrementAndGet() <= registryRatePerSec;
    }
}
