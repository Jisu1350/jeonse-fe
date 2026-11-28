package com.jeonsefe.was;

import org.springframework.jdbc.core.JdbcTemplate;

/** 테스트용: 한 매물만 처음 상태로 되돌림 (매물 195~200은 테스트 전용으로 씀) */
final class TestDb {

    private TestDb() {
    }

    static void resetListing(JdbcTemplate jdbc, long listingId) {
        jdbc.update("DELETE FROM application WHERE listing_id = ?", listingId);
        jdbc.update("UPDATE listing SET current_turn = 1, confirmed_application_id = NULL, fail_streak = 0 WHERE listing_id = ?", listingId);
        jdbc.update("UPDATE receipt_counter SET last_no = 0 WHERE listing_id = ?", listingId);
    }

    /** 신청을 직접 넣고 application_id를 돌려줌 */
    static long insertApp(JdbcTemplate jdbc, long listingId, int receiptNo, String verdict) {
        jdbc.update("INSERT INTO application (listing_id, user_id, receipt_no, policy_version, verdict) VALUES (?, ?, ?, 1, ?)",
                listingId, receiptNo, receiptNo, verdict);
        return jdbc.queryForObject("SELECT application_id FROM application WHERE listing_id = ? AND receipt_no = ?",
                Long.class, listingId, receiptNo);
    }
}
