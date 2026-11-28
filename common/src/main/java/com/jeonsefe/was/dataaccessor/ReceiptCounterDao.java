package com.jeonsefe.was.dataaccessor;

import java.sql.PreparedStatement;
import java.sql.ResultSet;

import org.springframework.jdbc.core.ConnectionCallback;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class ReceiptCounterDao {

    private static final String INCREMENT_SQL =
            "UPDATE receipt_counter SET last_no = LAST_INSERT_ID(last_no + 1) WHERE listing_id = ?";
    private static final String LAST_ID_SQL = "SELECT LAST_INSERT_ID()";

    private final JdbcTemplate jdbcTemplate;

    public ReceiptCounterDao(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    /**
     * 지시서 4-3. 행 잠금이 커밋까지 유지 → 커밋 순서 = 접수 순서 (F2).
     * LAST_INSERT_ID()는 연결(connection)마다 따로라서, 두 SQL을 같은 연결에서 실행한다.
     * 호출하는 쪽(ApplyService)의 트랜잭션 안에서 불려야 한다.
     */
    public int increment(Long listingId) {
        Integer no = jdbcTemplate.execute((ConnectionCallback<Integer>) con -> {
            try (PreparedStatement up = con.prepareStatement(INCREMENT_SQL)) {
                up.setLong(1, listingId);
                if (up.executeUpdate() != 1) {
                    throw new IllegalStateException("receipt_counter 행 없음: listing=" + listingId);
                }
            }
            try (PreparedStatement sel = con.prepareStatement(LAST_ID_SQL);
                 ResultSet rs = sel.executeQuery()) {
                rs.next();
                return rs.getInt(1);
            }
        });
        return no;
    }
}
