-- 지시서 4-2: 매물 1~200
INSERT INTO listing (listing_id, current_turn, confirmed_application_id, fail_streak)
WITH RECURSIVE seq (n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 200)
SELECT n, 1, NULL, 0 FROM seq;

INSERT INTO receipt_counter (listing_id, last_no)
WITH RECURSIVE seq (n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 200)
SELECT n, 0 FROM seq;
