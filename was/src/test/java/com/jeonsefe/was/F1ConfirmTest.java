package com.jeonsefe.was;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.Map;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIf;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import com.jeonsefe.was.confirm.ConfirmService;
import com.jeonsefe.was.entity.Verdict;
import com.jeonsefe.was.verify.VerificationStarter;

/** F1: 4번 PASS가 3번 판정보다 먼저 와도 4번 확정 안 됨, 3번 FAIL 뒤 4번 확정. 같은 판정 두 번 와도 결과 같음. */
@SpringBootTest
@ActiveProfiles("test")
@EnabledIf("com.jeonsefe.was.DbAvailable#isUp")
class F1ConfirmTest {

    private static final long LISTING = 199L;

    @Autowired ConfirmService confirmService;
    @Autowired JdbcTemplate jdbc;
    @MockBean VerificationStarter verificationStarter;

    private long app3;
    private long app4;

    @BeforeEach
    void setUp() {
        TestDb.resetListing(jdbc, LISTING);
        TestDb.insertApp(jdbc, LISTING, 1, "FAIL");
        TestDb.insertApp(jdbc, LISTING, 2, "FAIL");
        app3 = TestDb.insertApp(jdbc, LISTING, 3, "IN_PROGRESS");
        app4 = TestDb.insertApp(jdbc, LISTING, 4, "IN_PROGRESS");
        jdbc.update("UPDATE listing SET current_turn = 3, fail_streak = 2 WHERE listing_id = ?", LISTING);
    }

    @Test
    void 뒷번호_PASS가_먼저_와도_차례가_아니면_확정_안됨_앞번호_FAIL_뒤_확정() {
        // 4번 PASS 먼저 도착 (판정 먼저 저장 → 전달)
        jdbc.update("UPDATE application SET verdict = 'PASS' WHERE application_id = ?", app4);
        confirmService.onVerdict(app4, Verdict.PASS);
        assertThat(listing().get("confirmed_application_id")).isNull();
        assertThat(listing().get("current_turn")).isEqualTo(3);

        // 3번 FAIL 도착 → 차례 넘어감 → 이어서 처리(continueFrom)로 4번 확정
        jdbc.update("UPDATE application SET verdict = 'FAIL' WHERE application_id = ?", app3);
        confirmService.onVerdict(app3, Verdict.FAIL);
        assertThat(((Number) listing().get("confirmed_application_id")).longValue()).isEqualTo(app4);
        assertThat(listing().get("current_turn")).isEqualTo(4);
        assertThat(listing().get("fail_streak")).isEqualTo(0);

        // 멱등: 같은 판정이 두 번 와도 결과 같음
        confirmService.onVerdict(app3, Verdict.FAIL);
        confirmService.onVerdict(app4, Verdict.PASS);
        assertThat(((Number) listing().get("confirmed_application_id")).longValue()).isEqualTo(app4);
        assertThat(listing().get("current_turn")).isEqualTo(4);
    }

    @Test
    void 확정_뒤_늦게_온_PASS로_확정이_바뀌지_않음() {
        jdbc.update("UPDATE application SET verdict = 'PASS' WHERE application_id = ?", app3);
        confirmService.onVerdict(app3, Verdict.PASS);
        assertThat(((Number) listing().get("confirmed_application_id")).longValue()).isEqualTo(app3);

        jdbc.update("UPDATE application SET verdict = 'PASS' WHERE application_id = ?", app4);
        confirmService.onVerdict(app4, Verdict.PASS);
        assertThat(((Number) listing().get("confirmed_application_id")).longValue()).isEqualTo(app3);
    }

    private Map<String, Object> listing() {
        return jdbc.queryForMap("SELECT current_turn, confirmed_application_id, fail_streak FROM listing WHERE listing_id = ?", LISTING);
    }
}
