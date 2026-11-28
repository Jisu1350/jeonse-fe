package com.jeonsefe.was.verify;

import java.net.InetAddress;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.dataaccessor.ListingDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Listing;

import jakarta.annotation.PreDestroy;

/** 지시서 5-4 (세트 3, F4). K = min(window.base + failStreak, window.max) */
@Service
public class VerificationStarter {

    private static final Logger log = LoggerFactory.getLogger(VerificationStarter.class);

    private final ListingDao listingDao;
    private final ApplicationDao applicationDao;
    private final PipelineExecutor pipelineExecutor;
    private final int windowBase;
    private final int windowMax;
    private final String server = hostname();

    /** 검증 스레드 풀 (verify.threads). 아직 시작 안 한 작업 → 매물 번호 (cancelUnsent용) */
    private final ThreadPoolExecutor pool;
    private final Map<Runnable, Long> queuedListing = new ConcurrentHashMap<>();

    public VerificationStarter(ListingDao listingDao,
                               ApplicationDao applicationDao,
                               PipelineExecutor pipelineExecutor,
                               @Value("${window.base}") int windowBase,
                               @Value("${window.max}") int windowMax,
                               @Value("${verify.threads}") int threads) {
        this.listingDao = listingDao;
        this.applicationDao = applicationDao;
        this.pipelineExecutor = pipelineExecutor;
        this.windowBase = windowBase;
        this.windowMax = windowMax;
        AtomicInteger seq = new AtomicInteger();
        this.pool = new ThreadPoolExecutor(threads, threads, 60L, TimeUnit.SECONDS, new LinkedBlockingQueue<>(),
                r -> {
                    Thread t = new Thread(r, "verify-" + seq.incrementAndGet());
                    t.setDaemon(true);
                    return t;
                });
    }

    /** 접수됨: 앞 K명 안이면 검증 시작 */
    public void onApplied(Long listingId, int receiptNo) {
        Listing listing = listingDao.findById(listingId);
        if (listing == null || listing.getConfirmedApplicationId() != null) {
            return;
        }
        if (receiptNo <= listing.getCurrentTurn() + windowK(listing)) {
            Application app = applicationDao.findByTurn(listingId, receiptNo);
            if (app != null) {
                start(app);
            }
        }
    }

    /** 차례 넘어감: turn ~ turn+K 검증 시작 (이미 시작된 건은 markStarted가 0행이라 건너뜀) */
    public void onTurnPassed(Long listingId, int turn) {
        Listing listing = listingDao.findById(listingId);
        if (listing == null || listing.getConfirmedApplicationId() != null) {
            return;
        }
        int k = windowK(listing);
        for (int r = turn; r <= turn + k; r++) {
            Application app = applicationDao.findByTurn(listingId, r);
            if (app != null) {
                start(app);
            }
        }
    }

    /** 이 서버의 검증 스레드 풀 대기열에서 해당 매물의 아직 시작 안 한 작업을 뺀다 */
    public void cancelUnsent(Long listingId) {
        int removed = 0;
        for (Map.Entry<Runnable, Long> e : queuedListing.entrySet()) {
            if (listingId.equals(e.getValue()) && pool.remove(e.getKey())) {
                queuedListing.remove(e.getKey());
                removed++;
            }
        }
        if (removed > 0) {
            log.info("cancelUnsent listing={} removed={}", listingId, removed);
        }
    }

    private int windowK(Listing listing) {
        return Math.min(windowBase + listing.getFailStreak(), windowMax);
    }

    private void start(Application app) {
        Long applicationId = app.getApplicationId();
        if (applicationDao.markStarted(applicationId) != 1) {   // 1행일 때만 (다른 WAS와 중복 방지)
            return;
        }
        Runnable[] self = new Runnable[1];
        self[0] = () -> {
            queuedListing.remove(self[0]);
            try {
                pipelineExecutor.run(applicationId);
            } catch (RuntimeException e) {
                log.error("검증 실행 오류 app={} : {}", applicationId, e.toString(), e);
            }
        };
        queuedListing.put(self[0], app.getListingId());
        pool.execute(self[0]);
        log.info("EVENT VERIFY_STARTED at={} server={} app={} listing={} receipt={}",
                System.currentTimeMillis(), server, applicationId, app.getListingId(), app.getReceiptNo());
    }

    @PreDestroy
    void shutdown() {
        pool.shutdownNow();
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
