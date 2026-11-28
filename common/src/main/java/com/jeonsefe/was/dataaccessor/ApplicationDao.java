package com.jeonsefe.was.dataaccessor;

import java.sql.PreparedStatement;
import java.sql.Statement;
import java.util.List;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Repository;

import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Verdict;

@Repository
public class ApplicationDao {

    private static final String COLUMNS =
            "application_id, listing_id, user_id, receipt_no, policy_version, verdict";

    private static final String INSERT_SQL =
            "INSERT INTO application (listing_id, user_id, receipt_no, policy_version, verdict) VALUES (?, ?, ?, ?, ?)";
    private static final String FIND_BY_ID_SQL =
            "SELECT " + COLUMNS + " FROM application WHERE application_id = ?";
    private static final String FIND_BY_TURN_SQL =
            "SELECT " + COLUMNS + " FROM application WHERE listing_id = ? AND receipt_no = ?";
    private static final String SAVE_VERDICT_SQL =
            "UPDATE application SET verdict = ? WHERE application_id = ?";
    private static final String MARK_STARTED_SQL =
            "UPDATE application a JOIN listing l ON a.listing_id = l.listing_id SET a.verdict = 'IN_PROGRESS' "
            + "WHERE a.application_id = ? AND a.verdict = 'WAITING' AND l.confirmed_application_id IS NULL";

    private static final RowMapper<Application> MAPPER = (rs, i) -> {
        Application a = new Application();
        a.setApplicationId(rs.getLong("application_id"));
        a.setListingId(rs.getLong("listing_id"));
        a.setUserId(rs.getLong("user_id"));
        a.setReceiptNo(rs.getInt("receipt_no"));
        a.setPolicyVersion(rs.getInt("policy_version"));
        a.setVerdict(Verdict.valueOf(rs.getString("verdict")));
        return a;
    };

    private final JdbcTemplate jdbcTemplate;

    public ApplicationDao(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    /** 저장 후 만들어진 application_id를 application 객체에 채운다. */
    public void insert(Application application) {
        KeyHolder keys = new GeneratedKeyHolder();
        jdbcTemplate.update(con -> {
            PreparedStatement ps = con.prepareStatement(INSERT_SQL, Statement.RETURN_GENERATED_KEYS);
            ps.setLong(1, application.getListingId());
            ps.setLong(2, application.getUserId());
            ps.setInt(3, application.getReceiptNo());
            ps.setInt(4, application.getPolicyVersion());
            Verdict v = application.getVerdict() == null ? Verdict.WAITING : application.getVerdict();
            ps.setString(5, v.name());
            return ps;
        }, keys);
        application.setApplicationId(keys.getKey().longValue());
    }

    /** 없으면 null */
    public Application findById(Long applicationId) {
        List<Application> list = jdbcTemplate.query(FIND_BY_ID_SQL, MAPPER, applicationId);
        return list.isEmpty() ? null : list.get(0);
    }

    /** turn = 접수번호. 없으면 null */
    public Application findByTurn(Long listingId, int turn) {
        List<Application> list = jdbcTemplate.query(FIND_BY_TURN_SQL, MAPPER, listingId, turn);
        return list.isEmpty() ? null : list.get(0);
    }

    public void saveVerdict(Long applicationId, Verdict verdict) {
        jdbcTemplate.update(SAVE_VERDICT_SQL, verdict.name(), applicationId);
    }

    /** 1행이면 내가 시작, 0행이면 이미 누가 시작했거나 확정됨 (F4) */
    public int markStarted(Long applicationId) {
        return jdbcTemplate.update(MARK_STARTED_SQL, applicationId);
    }
}
