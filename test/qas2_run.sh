#!/usr/bin/env bash
# QAS2 (등기부 장애 후 복구) - 지시서 13-3, 12번 4-3
# 사용:
#   bash test/qas2_run.sh N                 로컬 docker-compose (기본)
#   TARGET=aws bash test/qas2_run.sh N      AWS: Mock 서버(EC2) 안에서 실행. infra/outputs.env를 읽음
# 결과: test/results/qas2_<환경>_<날짜시각>.csv (+ 회차별 진행 로그)
# 정리: python3 test/analyze_qas2.py <csv>
#
# 회차마다:
#  1) pending_request 비우기, 신청 4,800건을 DB에 직접 넣기(매물 1~200 × 24건, IN_PROGRESS), Mock reset(등기부 한도 초당 10)
#  2) Mock 등기부 down
#  3) gateway에 4,800건을 초당 50건 → 보류 수가 4,800인지 확인, 그때의 최대 request_id 기록
#  4) Mock 지연 40~60초, 등기부 up(errorRate 0.05) → T_rec
#  5) 복구 중에도 새 요청 초당 4건 (재는 대상 아님, F3 확인: 모두 WAITING이어야 함)
#  6) 1초마다 request_id <= 최대값 AND status <> 'DONE' 개수 → 0이면 T_end. 900초 넘으면 실패
set -u

# ================= 바꾸기 쉬운 값 =================
LISTINGS=200           # 매물 1~200
PER_LISTING=24         # 매물마다 신청 수 → 4,800건
F3_PER_LISTING=15      # F3 확인용 새 요청에 쓸 신청 (매물마다 접수번호 25~39)
SEND_RATE=50           # 3) 보내는 속도(건/초)
F3_RATE=4              # 5) 복구 중 새 요청(건/초)
LAT_MIN=40000          # 4) 등기부 응답 지연(ms)
LAT_MAX=60000
ERROR_RATE=0.05        # 4) 복구 후 등기부 오류 비율
LIMIT_S=600            # 합격 기준(초)
GIVE_UP_S=900          # 이 시간이 지나도 0이 안 되면 실패
DRAIN_S=60             # 회차 사이: 남은 검증을 빨리 끝내도록 지연을 줄이고 기다리는 시간
# ==================================================

N="${1:-1}"
TARGET="${TARGET:-local}"
cd "$(dirname "$0")/.." || exit 1
RESULTS_DIR="${RESULTS_DIR:-test/results}"   # AWS(aws_run.sh)에서는 ~/results
mkdir -p "$RESULTS_DIR"
STAMP=$(date +%Y%m%d_%H%M%S)
CSV="${RESULTS_DIR}/qas2_${TARGET}_${STAMP}.csv"
TMP="${RESULTS_DIR}/qas2_${TARGET}_${STAMP}_tmp"
mkdir -p "$TMP"

if [ "$TARGET" = "aws" ]; then
  # infra/outputs.env에 필요한 값: GATEWAY_URL(예 http://10.0.1.23:8080), DB_HOST, DB_USER, DB_PASSWORD
  # Mock 서버 안에서 돌기 때문에 Mock은 localhost
  if [ -f "$HOME/outputs.env" ] && grep -q '^ON_MOCK=1' "$HOME/outputs.env"; then
    # infra/deploy.sh가 Mock 서버에 만든 접속 정보 (GW, RDS_ENDPOINT, DB_USER, DB_PASSWORD, PRIV_GW)
    set -a; . "$HOME/outputs.env"; set +a
    GATEWAY_URL="${GATEWAY_URL:-$GW}"; DB_HOST="${DB_HOST:-$RDS_ENDPOINT}"
  else
    set -a; . infra/outputs.env; set +a
  fi
  GW_URL="$GATEWAY_URL"
  MOCK_URL="http://localhost:8080"
  export MYSQL_PWD="$DB_PASSWORD"
  sql() { mysql -N -h "$DB_HOST" -u "$DB_USER" jeonse 2>&1 | grep -v "Using a password"; }
  breaker_opens() {   # gateway 서버 로그에서 이 회차(SINCE_MS 이후) BREAKER_OPEN 수
    ssh -i "$HOME/.ssh/jeonse-key.pem" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
      ec2-user@"${PRIV_GW}" "grep 'EVENT BREAKER_OPEN' /var/log/jeonse/gw.log" 2>/dev/null \
      | awk -v s="$SINCE_MS" '{ if (match($0,/at=[0-9]+/)) { t=substr($0,RSTART+3,RLENGTH-3); if (t+0>=s) n++ } } END { print n+0 }'
  }
else
  GW_URL="http://localhost:8082"
  MOCK_URL="http://localhost:8081"
  sql() {
    docker compose exec -T mysql sh -c 'exec mysql -N -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE"' 2>&1 \
      | grep -v "Using a password"
  }
  breaker_opens() { docker compose logs --since "$1" gateway 2>/dev/null | grep -c "EVENT BREAKER_OPEN"; }
fi

mock() { curl -s -X POST "${MOCK_URL}$1" >/dev/null; }
now_ms() { date +%s%3N; }
log() { echo "[$(date +%H:%M:%S)] $*"; }

PY=""
for p in python3 python; do
  if "$p" -c "import sys" >/dev/null 2>&1; then PY="$p"; break; fi
done
[ -z "$PY" ] && { echo "python3가 없습니다"; exit 1; }

reset_db() {
  sql <<SQL
SET SESSION cte_max_recursion_depth = 100000;
DELETE FROM pending_request;
DELETE FROM application;
UPDATE listing SET current_turn = 1, confirmed_application_id = NULL, fail_streak = 0;
UPDATE receipt_counter SET last_no = $((PER_LISTING + F3_PER_LISTING));
INSERT INTO application (listing_id, user_id, receipt_no, policy_version, verdict)
WITH RECURSIVE n AS (SELECT 1 AS i UNION ALL SELECT i + 1 FROM n WHERE i < $((LISTINGS * (PER_LISTING + F3_PER_LISTING))))
SELECT ((i - 1) DIV $((PER_LISTING + F3_PER_LISTING))) + 1, i, ((i - 1) MOD $((PER_LISTING + F3_PER_LISTING))) + 1, 1, 'IN_PROGRESS' FROM n;
SQL
  sql <<SQL > "$TMP/main_ids.txt"
SELECT application_id, receipt_no FROM application WHERE receipt_no <= ${PER_LISTING} ORDER BY application_id;
SQL
  sql <<SQL > "$TMP/f3_ids.txt"
SELECT application_id, receipt_no FROM application WHERE receipt_no > ${PER_LISTING} ORDER BY receipt_no, application_id;
SQL
}

echo "run,t_rec,t_end,recovery_s,pass,breaker_open_count,pending_at_rec,f3_sent,f3_direct" > "$CSV"
log "QAS2 ${N}회 시작 (TARGET=${TARGET}) -> ${CSV}"

for r in $(seq 1 "$N"); do
  log "=== 회차 ${r}/${N} ==="
  SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  SINCE_MS=$(now_ms)

  # 1) 초기화
  mock "/admin/reset"
  reset_db
  MAIN_N=$(wc -l < "$TMP/main_ids.txt")
  log "  신청 넣음: 측정 ${MAIN_N}건, F3용 $(wc -l < "$TMP/f3_ids.txt")건"

  # 2) 등기부 down
  mock "/admin/registry/down"

  # 3) 4,800건을 초당 SEND_RATE건
  log "  gateway에 ${MAIN_N}건 보내는 중 (초당 ${SEND_RATE}건, 약 $((MAIN_N / SEND_RATE))초)"
  SENT=$("$PY" test/qas2_send.py "$GW_URL" "$TMP/main_ids.txt" "$SEND_RATE")
  sleep 3
  PENDING=$(echo "SELECT COUNT(*) FROM pending_request WHERE status <> 'DONE';" | sql | tail -1)
  MAX_ID=$(echo "SELECT COALESCE(MAX(request_id),0) FROM pending_request;" | sql | tail -1)
  log "  보낸 결과(sent,waiting,pass,fail,error)=${SENT}  보류=${PENDING} (${MAIN_N}이어야 함)  최대 request_id=${MAX_ID}"

  # 4) 지연 40~60초, 등기부 up → T_rec
  mock "/admin/latency?min=${LAT_MIN}&max=${LAT_MAX}"
  mock "/admin/registry/up?errorRate=${ERROR_RATE}"
  T_REC=$(now_ms)
  log "  등기부 up (T_rec)"

  # 5) F3: 새 요청 초당 F3_RATE건 (T_end까지)
  STOP="$TMP/stop_f3"
  rm -f "$STOP"
  "$PY" test/qas2_send.py "$GW_URL" "$TMP/f3_ids.txt" "$F3_RATE" "$STOP" > "$TMP/f3_result.txt" &
  F3_PID=$!

  # 6) 1초마다 남은 수 확인
  T_END=""
  while true; do
    LEFT=$(echo "SELECT COUNT(*) FROM pending_request WHERE request_id <= ${MAX_ID} AND status <> 'DONE';" | sql | tail -1)
    NOW=$(now_ms)
    ELAPSED=$(( (NOW - T_REC) / 1000 ))
    if [ "$LEFT" = "0" ]; then T_END=$NOW; break; fi
    if [ "$ELAPSED" -ge "$GIVE_UP_S" ]; then break; fi
    if [ $((ELAPSED % 30)) -eq 0 ]; then log "    ${ELAPSED}초: 남은 ${LEFT}건"; fi
    sleep 1
  done

  touch "$STOP"
  wait "$F3_PID" 2>/dev/null
  F3=$(tail -1 "$TMP/f3_result.txt")          # sent,waiting,pass,fail,error
  F3_SENT=$(echo "$F3" | cut -d, -f1)
  F3_DIRECT=$(( $(echo "$F3" | cut -d, -f3) + $(echo "$F3" | cut -d, -f4) ))   # 보류되지 않고 바로 판정된 수 (0이어야 F3)

  OPENS=$(breaker_opens "$SINCE")
  if [ -n "$T_END" ]; then
    REC=$("$PY" -c "print(f'{(${T_END}-${T_REC})/1000:.1f}')")
    PASS=$("$PY" -c "print('true' if (${T_END}-${T_REC})/1000 <= ${LIMIT_S} else 'false')")
  else
    T_END="NA"; REC="inf"; PASS="false"
  fi
  echo "${r},${T_REC},${T_END},${REC},${PASS},${OPENS},${PENDING},${F3_SENT},${F3_DIRECT}" >> "$CSV"
  log "  결과: 복구 ${REC}초, 합격 ${PASS}, 차단기 열림 ${OPENS}번, F3 새 요청 ${F3_SENT}건 중 바로 판정 ${F3_DIRECT}건"

  # 회차 사이: 남은 검증(업체 3종)을 빨리 끝내도록 지연을 줄이고 기다림
  if [ "$r" -lt "$N" ]; then
    mock "/admin/latency?min=100&max=200"
    log "  다음 회차 전 ${DRAIN_S}초 대기"
    sleep "$DRAIN_S"
  fi
done

mock "/admin/reset"
log "끝. 결과: ${CSV}"
log "정리: ${PY} test/analyze_qas2.py ${CSV}"
