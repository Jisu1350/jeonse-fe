#!/usr/bin/env bash
# QAS1 (확정 서버 장애 중 확정 유지) - 로컬 docker-compose 시험
# 사용: bash test/qas1_run.sh N      (N회 반복, 기본 1)
# 결과: test/results/qas1_<날짜시각>.csv  + 회차별 EVENT 로그 폴더
set -u
export MSYS_NO_PATHCONV=1   # Git Bash/MSYS에서 경로 자동 변환 끄기

# ================= 바꾸기 쉬운 값 =================
LOAD_SECONDS=80        # 부하를 넣는 시간(초)
LISTINGS_PER_SEC=2     # 1초에 새로 여는 매물 수
APPS_PER_LISTING=10    # 매물마다 신청 수
KILL_AFTER=10          # 부하 시작 몇 초 뒤 WAS를 죽일지
WINDOW=10              # T0 뒤 몇 초 안에 저장된 판정을 잴지
OBSERVE=60             # 죽인 뒤 관찰 시간(초)
LIMIT_S=20             # 합격 기준(초)
MOCK_LAT_MIN=2000      # Mock 검증 응답 지연 최소(ms)
MOCK_LAT_MAX=4000      # Mock 검증 응답 지연 최대(ms)
MOCK_FAIL_RATE=0.3     # Mock 탈락 비율
REGISTRY_RATE=1000     # Mock 등기부 초당 한도 (QAS1 전용. QAS2 때는 10)
MAX_LISTING=197        # 쓸 매물 번호 최대 (198~200은 단위 테스트용)
DRAIN=60               # 회차 사이에 남은 검증이 끝나길 기다리는 시간(초)
FRONT_URL="http://localhost"
MOCK_URL="http://localhost:8081"
# ==================================================

N="${1:-1}"
cd "$(dirname "$0")/.." || exit 1
mkdir -p test/results
STAMP=$(date +%Y%m%d_%H%M%S)
CSV="test/results/qas1_${STAMP}.csv"
LOGDIR="test/results/qas1_${STAMP}_logs"
mkdir -p "$LOGDIR"
echo "run,killed_was,t0,verdicts_in_window,max_delay_s,resent_count,unmatched,pass" > "$CSV"

# python 찾기 (Windows는 python3가 가짜 바로가기인 경우가 있어서 실제로 실행해 봄)
PY=""
for p in python python3 py; do
  if "$p" -c "import sys" >/dev/null 2>&1; then PY="$p"; break; fi
done
if [ -z "$PY" ]; then echo "python을 찾을 수 없습니다. python을 설치하세요."; exit 1; fi

now_ms() { date +%s%3N; }

# mysql 컨테이너 안에서 SQL 실행 (비밀번호·DB 이름은 컨테이너 환경변수에서 읽음)
sql() {
  docker compose exec -T mysql sh -c 'exec mysql --force -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE"' 2>&1 \
    | grep -v "Using a password"
}

reset_db() {
  sql <<'SQL'
SET FOREIGN_KEY_CHECKS=0;
UPDATE listing SET current_turn=1, confirmed_application_id=NULL, fail_streak=0;
DELETE FROM pending_request;
DELETE FROM application;
UPDATE receipt_counter SET last_no=0;
SET FOREIGN_KEY_CHECKS=1;
SELECT CONCAT('reset ok: application=', (SELECT COUNT(*) FROM application),
              ', confirmed listing=', (SELECT COUNT(*) FROM listing WHERE confirmed_application_id IS NOT NULL)) AS check_result;
SQL
}

mock() { curl -s -X POST "${MOCK_URL}$1" >/dev/null; }

wait_health() {   # $1 = was1 / was2 / was3
  for _ in $(seq 1 90); do
    if docker compose exec -T front curl -s "http://$1:8080/actuator/health" 2>/dev/null | grep -q '"UP"'; then
      return 0
    fi
    sleep 2
  done
  echo "  WARN: $1 헬스가 UP이 안 됨"
  return 1
}

load() {
  local lid=1
  for _ in $(seq 1 "$LOAD_SECONDS"); do
    for _j in $(seq 1 "$LISTINGS_PER_SEC"); do
      if [ "$lid" -le "$MAX_LISTING" ]; then
        for _k in $(seq 1 "$APPS_PER_LISTING"); do
          curl -s -o /dev/null -m 10 -X POST "${FRONT_URL}/api/applications" \
            -H "X-Demo-User: 1" -H "Content-Type: application/json" \
            -d "{\"listingId\":${lid}}" &
        done
        lid=$((lid + 1))
      fi
    done
    sleep 1
  done
  wait
}

echo "QAS1 시험 ${N}회 시작 -> ${CSV}"
for r in $(seq 1 "$N"); do
  K=$(( (r - 1) % 3 + 1 ))
  W="was${K}"
  echo "=== 회차 ${r}/${N}: ${W} 종료 ==="

  # 1) 초기화
  reset_db
  # 2) Mock 설정 (reset 하면 등기부 한도가 10으로 돌아가므로 rate는 reset 뒤에)
  mock "/admin/reset"
  mock "/admin/registry/rate?perSec=${REGISTRY_RATE}"
  mock "/admin/latency?min=${MOCK_LAT_MIN}&max=${MOCK_LAT_MAX}"
  mock "/admin/fail-rate?value=${MOCK_FAIL_RATE}"

  # 3) 부하 시작
  SINCE=$(date -u -d '5 seconds ago' +%Y-%m-%dT%H:%M:%SZ)
  load &
  LOAD_PID=$!

  # 4) KILL_AFTER초 뒤 T0 기록 + WAS 죽이기
  sleep "$KILL_AFTER"
  T0=$(now_ms)
  docker compose kill "$W" >/dev/null 2>&1

  # 5) 관찰
  sleep "$OBSERVE"

  # 6) 로그 수집 + 계산
  LOG="${LOGDIR}/run${r}_${W}.log"
  docker compose logs --no-log-prefix --since "$SINCE" was1 was2 was3 2>/dev/null | grep "EVENT " > "$LOG"
  ROW=$("$PY" test/qas1_calc.py "$LOG" "$T0" "$WINDOW" "$OBSERVE" "$LIMIT_S")
  echo "${r},${W},${T0},${ROW}" >> "$CSV"
  echo "  결과: verdicts,max_delay_s,resent,unmatched,pass = ${ROW}"

  # 7) WAS 살리기, 부하 끝 대기, 남은 검증 정리
  docker compose start "$W" >/dev/null 2>&1
  wait "$LOAD_PID" 2>/dev/null
  if [ "$r" -lt "$N" ]; then
    echo "  다음 회차 전 ${DRAIN}초 대기 (남은 검증 정리)"
    sleep "$DRAIN"
  fi
  wait_health "$W"
done

echo "끝. 결과 파일: ${CSV}"
echo "정리: ${PY} test/analyze.py ${CSV}"
