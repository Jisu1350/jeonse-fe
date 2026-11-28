-- 지시서 4-1 그대로
CREATE TABLE listing (
  listing_id                BIGINT PRIMARY KEY,
  current_turn              INT    NOT NULL DEFAULT 1,
  confirmed_application_id  BIGINT NULL,
  fail_streak               INT    NOT NULL DEFAULT 0
);

CREATE TABLE receipt_counter (
  listing_id  BIGINT PRIMARY KEY,
  last_no     INT    NOT NULL DEFAULT 0
);

CREATE TABLE application (
  application_id  BIGINT AUTO_INCREMENT PRIMARY KEY,
  listing_id      BIGINT NOT NULL,
  user_id         BIGINT NOT NULL,
  receipt_no      INT    NOT NULL,
  policy_version  INT    NOT NULL,
  verdict         ENUM('WAITING','IN_PROGRESS','PASS','FAIL') NOT NULL DEFAULT 'WAITING',
  UNIQUE KEY uk_listing_receipt (listing_id, receipt_no)
);

CREATE TABLE pending_request (
  request_id      BIGINT AUTO_INCREMENT PRIMARY KEY,
  application_id  BIGINT NOT NULL,
  listing_id      BIGINT NOT NULL,
  receipt_no      INT    NOT NULL,
  status          ENUM('WAITING','SENDING','DONE') NOT NULL DEFAULT 'WAITING',
  KEY idx_status_request (status, request_id)
);
