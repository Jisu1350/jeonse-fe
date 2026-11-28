package com.jeonsefe.was.dataaccessor;

import java.util.List;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;

import com.jeonsefe.was.entity.PendingRequest;
import com.jeonsefe.was.entity.PendingStatus;

/** 세트 2(gateway)에서 씀. 오늘(11/28)은 SQL만 지시서 4-3대로 넣어 두고, gateway는 아직 부르지 않음. */
@Repository
public class PendingRequestDao {

    private static final String COLUMNS = "request_id, application_id, listing_id, receipt_no, status";

    private static final String ENQUEUE_SQL =
            "INSERT INTO pending_request (application_id, listing_id, receipt_no) "
            + "SELECT ?, listing_id, ? FROM application WHERE application_id = ?";
    private static final String PEEK_FIRST_SQL =
            "SELECT " + COLUMNS + " FROM pending_request WHERE status = 'WAITING' ORDER BY request_id LIMIT 1";
    private static final String TAKE_NEXT_SELECT_SQL =
            "SELECT " + COLUMNS + " FROM pending_request WHERE status = 'WAITING' ORDER BY request_id LIMIT 1 FOR UPDATE SKIP LOCKED";
    private static final String TAKE_NEXT_UPDATE_SQL =
            "UPDATE pending_request SET status = 'SENDING' WHERE request_id = ?";
    private static final String PUT_BACK_SQL =
            "UPDATE pending_request SET status = 'WAITING' WHERE request_id = ?";
    private static final String MARK_DONE_SQL =
            "UPDATE pending_request SET status = 'DONE' WHERE request_id = ?";
    private static final String COUNT_WAITING_SQL =
            "SELECT COUNT(*) FROM pending_request WHERE status IN ('WAITING','SENDING')";

    private static final RowMapper<PendingRequest> MAPPER = (rs, i) -> {
        PendingRequest p = new PendingRequest();
        p.setRequestId(rs.getLong("request_id"));
        p.setApplicationId(rs.getLong("application_id"));
        p.setListingId(rs.getLong("listing_id"));
        p.setReceiptNo(rs.getInt("receipt_no"));
        p.setStatus(PendingStatus.valueOf(rs.getString("status")));
        return p;
    };

    private final JdbcTemplate jdbcTemplate;

    public PendingRequestDao(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    public void enqueue(Long applicationId, int receiptNo) {
        jdbcTemplate.update(ENQUEUE_SQL, applicationId, receiptNo, applicationId);
    }

    /** 없으면 null */
    public PendingRequest peekFirst() {
        List<PendingRequest> list = jdbcTemplate.query(PEEK_FIRST_SQL, MAPPER);
        return list.isEmpty() ? null : list.get(0);
    }

    /** 같은 건을 두 번 보내지 않음. 없으면 null */
    @Transactional
    public PendingRequest takeNext() {
        List<PendingRequest> list = jdbcTemplate.query(TAKE_NEXT_SELECT_SQL, MAPPER);
        if (list.isEmpty()) {
            return null;
        }
        PendingRequest p = list.get(0);
        jdbcTemplate.update(TAKE_NEXT_UPDATE_SQL, p.getRequestId());
        p.setStatus(PendingStatus.SENDING);
        return p;
    }

    /** request_id가 그대로라 원래 자리 */
    public void putBack(Long requestId) {
        jdbcTemplate.update(PUT_BACK_SQL, requestId);
    }

    public void markDone(Long requestId) {
        jdbcTemplate.update(MARK_DONE_SQL, requestId);
    }

    public int countWaiting() {
        Integer n = jdbcTemplate.queryForObject(COUNT_WAITING_SQL, Integer.class);
        return n == null ? 0 : n;
    }
}
