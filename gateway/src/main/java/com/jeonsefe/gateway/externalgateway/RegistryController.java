package com.jeonsefe.gateway.externalgateway;

import org.springframework.web.bind.annotation.RestController;

import com.jeonsefe.was.entity.Verdict;

/** POST /gateway/registry. TODO: 세트 2 구현 때 HTTP 연결 */
@RestController
public class RegistryController {

    private final CircuitBreaker circuitBreaker;

    public RegistryController(CircuitBreaker circuitBreaker) {
        this.circuitBreaker = circuitBreaker;
    }

    public Verdict check(Long applicationId, int receiptNo) {
        return circuitBreaker.request(applicationId, receiptNo);
    }
}
