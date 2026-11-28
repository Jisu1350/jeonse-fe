package com.jeonsefe.was.dataaccessor;

import java.util.List;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;

import com.jeonsefe.was.entity.Listing;

@Repository
public class ListingDao {

    private static final String CONFIRM_IF_TURN_SQL =
            "UPDATE listing SET confirmed_application_id = ?, fail_streak = 0 "
            + "WHERE listing_id = ? AND current_turn = ? AND confirmed_application_id IS NULL";
    private static final String PASS_TURN_SQL =
            "UPDATE listing SET current_turn = current_turn + 1, fail_streak = fail_streak + 1 "
            + "WHERE listing_id = ? AND current_turn = ? AND confirmed_application_id IS NULL";
    private static final String FIND_BY_ID_SQL =
            "SELECT listing_id, current_turn, confirmed_application_id, fail_streak FROM listing WHERE listing_id = ?";

    private static final RowMapper<Listing> MAPPER = (rs, i) -> {
        Listing l = new Listing();
        l.setListingId(rs.getLong("listing_id"));
        l.setCurrentTurn(rs.getInt("current_turn"));
        long confirmed = rs.getLong("confirmed_application_id");
        l.setConfirmedApplicationId(rs.wasNull() ? null : confirmed);
        l.setFailStreak(rs.getInt("fail_streak"));
        return l;
    };

    private final JdbcTemplate jdbcTemplate;

    public ListingDao(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    /** 1행 확정, 0행 끝 (F1) */
    public int confirmIfTurn(Long listingId, int turn, Long applicationId) {
        return jdbcTemplate.update(CONFIRM_IF_TURN_SQL, applicationId, listingId, turn);
    }

    /** 차례 넘기기 + 연속 탈락 수 +1 */
    public int passTurn(Long listingId, int turn) {
        return jdbcTemplate.update(PASS_TURN_SQL, listingId, turn);
    }

    /** 없으면 null */
    public Listing findById(Long listingId) {
        List<Listing> list = jdbcTemplate.query(FIND_BY_ID_SQL, MAPPER, listingId);
        return list.isEmpty() ? null : list.get(0);
    }
}
