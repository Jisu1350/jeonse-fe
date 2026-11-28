package com.jeonsefe.was.controller;

import java.util.Map;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

import com.jeonsefe.was.confirm.ConfirmService;
import com.jeonsefe.was.entity.Verdict;
import com.jeonsefe.was.verify.PipelineExecutor;

@RestController
public class InternalController {

    private final ConfirmService confirmService;
    private final PipelineExecutor pipelineExecutor;

    public InternalController(ConfirmService confirmService, PipelineExecutor pipelineExecutor) {
        this.confirmService = confirmService;
        this.pipelineExecutor = pipelineExecutor;
    }

    /** 3장 표의 메서드 (판정 받기). 모든 처리가 끝난 뒤에 반환 → 그때 200 */
    public void receiveVerdict(Long applicationId, Verdict verdict) {
        confirmService.onVerdict(applicationId, verdict);
    }

    /** 3장 표의 메서드 (등기부 결과 받기, 세트 2) */
    public void receiveRegistryResult(Long applicationId, Verdict verdict) {
        pipelineExecutor.onRegistryResult(applicationId, verdict);
    }

    /** HTTP 연결용 (public 아님). POST /internal/verdicts {"applicationId":…, "verdict":"PASS"} */
    @PostMapping("/internal/verdicts")
    ResponseEntity<Void> handleVerdict(@RequestBody Map<String, Object> body) {
        Long id = Long.valueOf(body.get("applicationId").toString());
        Verdict verdict = Verdict.valueOf(body.get("verdict").toString());
        receiveVerdict(id, verdict);
        return ResponseEntity.ok().build();
    }

    /** HTTP 연결용 (public 아님). POST /internal/registry-results {"applicationId":…, "verdict":"PASS"} */
    @PostMapping("/internal/registry-results")
    ResponseEntity<Void> handleRegistryResult(@RequestBody Map<String, Object> body) {
        Long id = Long.valueOf(body.get("applicationId").toString());
        Verdict verdict = Verdict.valueOf(body.get("verdict").toString());
        receiveRegistryResult(id, verdict);
        return ResponseEntity.ok().build();
    }
}
