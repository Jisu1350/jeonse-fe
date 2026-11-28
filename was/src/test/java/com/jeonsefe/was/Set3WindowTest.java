package com.jeonsefe.was;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIf;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.verify.PipelineExecutor;
import com.jeonsefe.was.verify.VerificationStarter;

/**
 * 세트 3: 연속 탈락 0·1·2·3 → K 2·3·4·5
 *   (onApplied는 접수번호 ≤ 현재 차례 + K 이면 시작 → 차례 1에서 시작되는 건수 = 1 + K)
 * F4: 확정 뒤 markStarted 0행
 */
@SpringBootTest
@ActiveProfiles("test")
@EnabledIf("com.jeonsefe.was.DbAvailable#isUp")
class Set3WindowTest {

    private static final long LISTING = 198L;

    @Autowired VerificationStarter verificationStarter;
    @Autowired ApplicationDao applicationDao;
    @Autowired JdbcTemplate jdbc;
    @MockBean PipelineExecutor pipelineExecutor;          // 실제 검증 호출은 하지 않음

    @ParameterizedTest(name = "연속 탈락 {0} → K {1}")
    @CsvSource({"0,2", "1,3", "2,4", "3,5", "6,8", "9,8"})
    void 연속_탈락_수에_따라_K(int failStreak, int expectedK) {
        TestDb.resetListing(jdbc, LISTING);
        for (int r = 1; r <= 12; r++) {
            TestDb.insertApp(jdbc, LISTING, r, "WAITING");
        }
        jdbc.update("UPDATE listing SET fail_streak = ? WHERE listing_id = ?", failStreak, LISTING);

        for (int r = 1; r <= 12; r++) {
            verificationStarter.onApplied(LISTING, r);
        }

        Integer started = jdbc.queryForObject(
                "SELECT COUNT(*) FROM application WHERE listing_id = ? AND verdict = 'IN_PROGRESS'", Integer.class, LISTING);
        Integer maxReceipt = jdbc.queryForObject(
                "SELECT MAX(receipt_no) FROM application WHERE listing_id = ? AND verdict = 'IN_PROGRESS'", Integer.class, LISTING);
        assertThat(maxReceipt - 1).as("K").isEqualTo(expectedK);
        assertThat(started).isEqualTo(1 + expectedK);
    }

    @Test
    void F4_확정_뒤_markStarted_0행() {
        TestDb.resetListing(jdbc, LISTING);
        long a1 = TestDb.insertApp(jdbc, LISTING, 1, "PASS");
        long a2 = TestDb.insertApp(jdbc, LISTING, 2, "WAITING");
        jdbc.update("UPDATE listing SET confirmed_application_id = ? WHERE listing_id = ?", a1, LISTING);

        assertThat(applicationDao.markStarted(a2)).isEqualTo(0);

        // 확정 전이면 1행, 두 번째는 0행 (다른 WAS와 중복 방지)
        jdbc.update("UPDATE listing SET confirmed_application_id = NULL WHERE listing_id = ?", LISTING);
        assertThat(applicationDao.markStarted(a2)).isEqualTo(1);
        assertThat(applicationDao.markStarted(a2)).isEqualTo(0);
    }
}
