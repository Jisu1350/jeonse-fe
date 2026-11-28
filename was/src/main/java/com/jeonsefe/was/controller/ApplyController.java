package com.jeonsefe.was.controller;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RestController;

import com.jeonsefe.was.apply.ApplyService;
import com.jeonsefe.was.entity.Application;

@RestController
public class ApplyController {

    private static final Logger log = LoggerFactory.getLogger(ApplyController.class);
    private static final Pattern USER_ID_CLAIM = Pattern.compile("\"user_id\"\\s*:\\s*\"?(\\d+)");

    private final ApplyService applyService;
    private final Environment environment;

    public ApplyController(ApplyService applyService, Environment environment) {
        this.applyService = applyService;
        this.environment = environment;
    }

    /** 3장 표의 메서드 (신청) */
    public Application apply(Long listingId, Long userId) {
        return applyService.issueReceiptNo(listingId, userId);
    }

    /**
     * HTTP 연결용 (public 아님). POST /api/applications, 본문 {"listingId": 7}
     * 응답 {"applicationId": 123, "receiptNo": 11}
     */
    @PostMapping("/api/applications")
    ResponseEntity<Map<String, Object>> handleApply(
            @RequestBody Map<String, Object> body,
            @RequestHeader(value = "Authorization", required = false) String authorization,
            @RequestHeader(value = "X-Demo-User", required = false) String demoUser) {
        Long listingId = toLong(body.get("listingId"));
        Long userId = readUserId(authorization, demoUser);
        if (listingId == null || userId == null) {
            return ResponseEntity.badRequest().body(Map.of("message", "listingId 또는 사용자 정보가 없습니다"));
        }
        try {
            Application app = apply(listingId, userId);
            Map<String, Object> res = new LinkedHashMap<>();
            res.put("applicationId", app.getApplicationId());
            res.put("receiptNo", app.getReceiptNo());
            return ResponseEntity.ok(res);
        } catch (DataAccessException | IllegalStateException e) {
            log.warn("신청 실패 listing={} : {}", listingId, e.toString());
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(Map.of("message", "다시 시도해 주세요"));
        }
    }

    /** 지시서 5-1: JWT payload의 user_id. demo 프로필(11-4)에서는 X-Demo-User 헤더. */
    private Long readUserId(String authorization, String demoUser) {
        if (demoUser != null && environment.acceptsProfiles(Profiles.of("demo"))) {
            return toLong(demoUser.trim());
        }
        if (authorization == null || !authorization.startsWith("Bearer ")) {
            return null;
        }
        String[] parts = authorization.substring("Bearer ".length()).split("\\.");
        if (parts.length < 2) {
            return null;
        }
        try {
            String payload = new String(Base64.getUrlDecoder().decode(parts[1]), StandardCharsets.UTF_8);
            Matcher m = USER_ID_CLAIM.matcher(payload);
            return m.find() ? Long.valueOf(m.group(1)) : null;
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    private Long toLong(Object v) {
        if (v == null) {
            return null;
        }
        try {
            return Long.valueOf(v.toString());
        } catch (NumberFormatException e) {
            return null;
        }
    }
}
