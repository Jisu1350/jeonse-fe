package com.jeonsefe.was;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIf;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import com.jeonsefe.was.apply.ApplyService;
import com.jeonsefe.was.verify.VerificationStarter;

/** F2: 같은 매물에 동시에 100건 → 접수번호 1~100, 겹침·빠짐 없음 */
@SpringBootTest
@ActiveProfiles("test")
@EnabledIf("com.jeonsefe.was.DbAvailable#isUp")
class F2ReceiptTest {

    private static final long LISTING = 200L;

    @Autowired ApplyService applyService;
    @Autowired JdbcTemplate jdbc;
    @MockBean VerificationStarter verificationStarter;   // 검증은 시작하지 않음

    @BeforeEach
    void reset() {
        TestDb.resetListing(jdbc, LISTING);
    }

    @Test
    void 동시_100건_접수번호_1부터_100() throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(32);
        List<Callable<Integer>> tasks = new ArrayList<>();
        for (int i = 0; i < 100; i++) {
            long user = i + 1;
            tasks.add(() -> applyService.issueReceiptNo(LISTING, user).getReceiptNo());
        }
        Set<Integer> numbers = new TreeSet<>();
        for (Future<Integer> f : pool.invokeAll(tasks)) {
            numbers.add(f.get());
        }
        pool.shutdown();

        assertThat(numbers).hasSize(100);
        assertThat(numbers).first().isEqualTo(1);
        assertThat(numbers).last().isEqualTo(100);
        Integer rows = jdbc.queryForObject("SELECT COUNT(*) FROM application WHERE listing_id = ?", Integer.class, LISTING);
        assertThat(rows).isEqualTo(100);
        Integer last = jdbc.queryForObject("SELECT last_no FROM receipt_counter WHERE listing_id = ?", Integer.class, LISTING);
        assertThat(last).isEqualTo(100);
    }
}
