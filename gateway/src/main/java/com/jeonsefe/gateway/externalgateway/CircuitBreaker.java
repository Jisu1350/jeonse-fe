package com.jeonsefe.gateway.externalgateway;

import org.springframework.stereotype.Service;

import com.jeonsefe.was.dataaccessor.PendingRequestDao;
import com.jeonsefe.was.entity.Verdict;

/** 지시서 5-5 (세트 2, F3). TODO: 세트 2 구현 때 채움 (11/28에는 껍데기만) */
@Service
public class CircuitBreaker {

    private final PendingRequestDao pendingRequestDao;
    private volatile BreakerState state = BreakerState.CLOSED;

    public CircuitBreaker(PendingRequestDao pendingRequestDao) {
        this.pendingRequestDao = pendingRequestDao;
    }

    public Verdict request(Long applicationId, int receiptNo) {
        // TODO 5-5
        throw new UnsupportedOperationException("TODO: 세트 2");
    }

    public void record(boolean success) {
        // TODO 5-5
    }

    public boolean probe() {
        // TODO 5-5
        return false;
    }

    public void drain() {
        // TODO 5-5
    }
}
