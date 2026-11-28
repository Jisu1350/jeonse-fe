package com.jeonsefe.was;

import java.sql.Connection;
import java.sql.DriverManager;

/**
 * DB(localhost:3306)가 떠 있을 때만 DB 테스트를 돌린다.
 * 안 떠 있으면 "skipped"로 표시됨 — skipped는 통과가 아니다! docker compose up -d mysql 후 다시 실행.
 */
public final class DbAvailable {

    private DbAvailable() {
    }

    public static boolean isUp() {
        String user = System.getenv().getOrDefault("DB_USER", "jeonse");
        String pw = System.getenv().getOrDefault("DB_PASSWORD", "");
        DriverManager.setLoginTimeout(2);
        try (Connection c = DriverManager.getConnection(
                "jdbc:mysql://localhost:3306/jeonse?useSSL=false&allowPublicKeyRetrieval=true&connectTimeout=2000",
                user, pw)) {
            return true;
        } catch (Exception e) {
            System.err.println("[DbAvailable] DB 연결 안 됨 → DB 테스트 건너뜀: " + e.getMessage());
            return false;
        }
    }
}
