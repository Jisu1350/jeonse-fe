package com.jeonsefe.was.controller;

import java.util.Map;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;

import com.jeonsefe.was.entity.ResultStatus;
import com.jeonsefe.was.notify.NotificationService;

@RestController
public class ResultController {

    private final NotificationService notificationService;

    public ResultController(NotificationService notificationService) {
        this.notificationService = notificationService;
    }

    /** 3장 표의 메서드 (결과 조회) */
    public ResultStatus getResult(Long applicationId) {
        return notificationService.findResult(applicationId);
    }

    /** HTTP 연결용 (public 아님). GET /api/applications/{id}/result → {"status": "CONFIRMED"} */
    @GetMapping("/api/applications/{id}/result")
    ResponseEntity<Map<String, Object>> handleGetResult(@PathVariable("id") Long id) {
        ResultStatus status = getResult(id);
        if (status == null) {
            return ResponseEntity.notFound().build();
        }
        return ResponseEntity.ok(Map.of("status", status.name()));
    }
}
