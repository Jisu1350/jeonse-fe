#!/usr/bin/env bash
# 넘겨주기 확인 (10_오늘_릴레이_구현.md ⑥). Git Bash / WSL / Mac 터미널에서:  bash infra/local/smoke.sh
# 먼저: docker compose up -d --build  (처음엔 빌드로 몇 분 걸림)
set -u
MOCK=${MOCK:-http://localhost:8081}
FRONT=${FRONT:-http://localhost}

echo "== 1) Mock 지연 1~2초, 탈락 0, 등기부 한도 기본(초당 10, gateway가 지킴)"
curl -s -X POST "$MOCK/admin/reset" >/dev/null
curl -s -X POST "$MOCK/admin/latency?min=1000&max=2000" >/dev/null
curl -s "$MOCK/admin/status"; echo

echo "== 2) 매물 1에 5번 신청"
for i in 1 2 3 4 5; do
  curl -s -X POST "$FRONT/api/applications" -H "X-Demo-User: $i" -H "Content-Type: application/json" -d '{"listingId":1}'; echo
done

echo "== 3) 15초 기다린 뒤 EVENT 로그"
sleep 15
docker compose logs was1 was2 was3 2>/dev/null | grep -oE "EVENT (VERIFY_STARTED|VERDICT_SAVED|VERDICT_RESENT|CONFIRM_DONE|CONFIRMED|TURN_PASSED).*" | tail -20

echo "== 3-2) 세트 2: 등기부 down → 매물 3에 신청 → 보류 → up → 검증이 이어져 확정"
set -a; . ./.env; set +a
pending() { docker compose exec -T mysql mysql -N -u"$DB_USER" -p"$DB_PASSWORD" jeonse -e "SELECT COUNT(*) FROM pending_request WHERE status IN ('WAITING','SENDING')" 2>/dev/null; }
curl -s -X POST "$MOCK/admin/registry/down" >/dev/null
for i in 1 2 3; do
  curl -s -X POST "$FRONT/api/applications" -H "X-Demo-User: $i" -H "Content-Type: application/json" -d '{"listingId":3}'; echo
done
sleep 5
echo "   보류: $(pending)건 (1건 이상이어야 함)"
curl -s -X POST "$MOCK/admin/registry/up?errorRate=0" >/dev/null
sleep 25
echo "   보류: $(pending)건 (0이어야 함)"
docker compose logs gateway 2>/dev/null | grep -oE "EVENT BREAKER_(OPEN|CLOSED).*" | tail -2
docker compose logs was1 was2 was3 2>/dev/null | grep -oE "EVENT (CONFIRMED|CONFIRM_DONE).* listing=3.*" | tail -3
echo "   (CONFIRMED listing=3 이 보이면 통과)"

echo "== 4) was2 죽이고 매물 2에 신청 (판정 일부가 죽은 was2로 가면 VERDICT_RESENT → 다른 WAS에서 CONFIRM_DONE)"
docker compose kill was2
for i in 1 2 3 4 5 6 7 8 9 10; do
  curl -s -X POST "$FRONT/api/applications" -H "X-Demo-User: $i" -H "Content-Type: application/json" -d '{"listingId":2}' >/dev/null
done
sleep 15
docker compose logs was1 was3 2>/dev/null | grep -oE "EVENT (VERDICT_RESENT|CONFIRM_DONE|VERDICT_SEND_FAILED).* listing=2.*" | tail -20
echo "   (VERDICT_RESENT가 안 보이면: 내부 LB가 이미 was2를 빼서 재전송이 필요 없었던 것. 신청을 더 많이 하거나 kill 직후 바로 신청)"

echo "== 5) was2 다시 켜기"
docker compose start was2
