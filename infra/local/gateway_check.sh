#!/usr/bin/env bash
# 세트 2·F3 확인 (12번 3-3, 3-4): bash infra/local/gateway_check.sh
# 먼저: docker compose up -d --build  (gateway 포함, WAS 3대 Started 확인)
set -u
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
MOCK=${MOCK:-http://localhost:8081}
FRONT=${FRONT:-http://localhost}
GW=${GW:-http://localhost:8082}
LISTING=${LISTING:-150}

sql() { docker compose exec -T mysql mysql -N -u"$DB_USER" -p"$DB_PASSWORD" jeonse -e "$1" 2>/dev/null; }
pending() { sql "SELECT COUNT(*) FROM pending_request WHERE status IN ('WAITING','SENDING')"; }
gw() { curl -s -X POST "$GW/gateway/registry" -H "Content-Type: application/json" -d "{\"applicationId\":$1,\"receiptNo\":$2}"; }

echo "== 0) Mock 초기화, 지연 1~2초 (등기부 한도 초당 10 그대로), 보류 비우기"
curl -s -X POST "$MOCK/admin/reset" >/dev/null
curl -s -X POST "$MOCK/admin/latency?min=1000&max=2000" >/dev/null
sql "DELETE FROM pending_request"

echo "== 1) 매물 $LISTING 에 신청 15건 만들기 (gateway에 넣을 신청 번호)"
IDS=()
for i in $(seq 1 15); do
  r=$(curl -s -X POST "$FRONT/api/applications" -H "X-Demo-User: $i" -H "Content-Type: application/json" -d "{\"listingId\":$LISTING}")
  IDS+=("$(echo "$r" | grep -oE '"applicationId":[0-9]+' | grep -oE '[0-9]+')")
done
echo "   applicationId: ${IDS[*]}"

echo "== 2) Mock 등기부 down → gateway에 15건"
curl -s -X POST "$MOCK/admin/registry/down" >/dev/null
n=1; for id in "${IDS[@]}"; do echo -n "   app=$id → "; gw "$id" "$n"; echo; n=$((n+1)); done
sleep 3
echo "   보류 수: $(pending)  (15 이어야 함)"
echo "   gateway 로그:"; docker compose logs gateway 2>/dev/null | grep -oE "EVENT BREAKER_OPEN.*" | tail -3
echo "   [기대] EVENT BREAKER_OPEN 한 줄"

echo "== 3) 열린 동안 새 요청은 바로 WAITING (F3)"
t0=$(date +%s%N); echo -n "   "; gw "${IDS[0]}" 99; t1=$(date +%s%N)
echo "   걸린 시간: $(( (t1-t0)/1000000 ))ms (1초보다 훨씬 짧아야 함)"
sql "DELETE FROM pending_request WHERE receipt_no = 99"

echo "== 4) Mock 등기부 up → 5초 안에 시험 호출 성공 → BREAKER_CLOSED → 보류가 앞에서부터 줄어듦"
curl -s -X POST "$MOCK/admin/registry/up?errorRate=0" >/dev/null
for s in $(seq 1 15); do
  sleep 1
  echo "   ${s}초: 보류 $(pending), 처리 순서(DONE) $(sql "SELECT GROUP_CONCAT(receipt_no ORDER BY request_id) FROM pending_request WHERE status='DONE'")"
done
docker compose logs gateway 2>/dev/null | grep -oE "EVENT BREAKER_CLOSED.*" | tail -1
echo "   [기대] EVENT BREAKER_CLOSED, 보류 0"
echo "== 5) WAS가 등기부 결과를 받았는지 (onRegistryResult)"
docker compose logs was1 was2 was3 2>/dev/null | grep -E "등기부 결과" | tail -5
echo "   (이 확인에서는 신청이 이미 다른 경로로 판정돼 '무시' 로그가 정상. 받기만 하면 됨)"
