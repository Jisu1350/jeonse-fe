#!/usr/bin/env bash
# JEONSE:FE 전략별 시연 (녹화용). Enter를 누를 때마다 한 단계씩 진행.
# 실행: cd ~/jeonse-fe-repo && bash infra/local/demo.sh
# 시작 전: docker compose down -v && docker compose up -d && sleep 60
cd "$(dirname "$0")/../.." || exit 1
[ -f .env ] && set -a && . ./.env && set +a

FRONT=http://localhost
MOCK=http://localhost:8081
B='\033[1;34m'; G='\033[1;32m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'

title() { echo; echo -e "${B}==================================================${N}"; echo -e "${B} $1${N}"; echo -e "${B}==================================================${N}"; }
say()   { echo -e "${Y}$1${N}"; }
next()  { echo; read -rp "▶ Enter를 누르면 다음으로 " _; }
now()   { date -u +%Y-%m-%dT%H:%M:%SZ; }
apply() { curl -s -m 10 -X POST "$FRONT/api/applications" -H "X-Demo-User: $2" \
            -H "Content-Type: application/json" -d "{\"listingId\":$1}"; echo; }
# ev <since> <패턴> [서비스...] : 그 시각 이후 EVENT 줄
ev()    { local s=$1 p=$2; shift 2; docker compose logs --since "$s" "$@" 2>/dev/null | grep -oE "EVENT ($p).*"; }
# wait_ev <since> <패턴> <초> [서비스...] : 패턴이 나올 때까지 기다림
wait_ev() { local s=$1 p=$2 t=$3; shift 3
  for ((i=0; i<t; i+=2)); do ev "$s" "$p" "$@" | grep -q . && return 0; printf "."; sleep 2; done
  echo; echo -e "${R}(${t}초 안에 ${p} 가 안 보임)${N}"; return 1; }
pending() { docker compose exec -T mysql mysql -N -u"${DB_USER:-}" -p"${DB_PASSWORD:-}" jeonse \
  -e "SELECT COUNT(*) FROM pending_request WHERE status IN ('WAITING','SENDING')" 2>/dev/null | tr -d '\r'; }

# ---------------------------------------------------------------
title "0단계: 준비 — Mock(가짜 외부 업체) 응답을 2~4초로"
curl -s -X POST "$MOCK/admin/reset" >/dev/null
curl -s -X POST "$MOCK/admin/latency?min=2000&max=4000" >/dev/null
curl -s "$MOCK/admin/status"; echo
say "실제 외부 검증은 40~60초 → 시연에서는 2~4초로 줄임"
next

# ---------------------------------------------------------------
title "1단계: 기본 흐름 + 세트 3 적응형 윈도 (매물 7, 11명 신청)"
code=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$MOCK/admin/fail?listing=7&upTo=10")
if [ "$code" = "200" ]; then say "Mock: 매물 7의 1~10번은 탈락하도록 설정"
else say "Mock: 매물별 탈락 설정이 없어 탈락 비율 50%로 대신함"
     curl -s -X POST "$MOCK/admin/fail-rate?value=0.5" >/dev/null; fi
T1=$(now)
for i in $(seq 1 11); do printf "신청 %2d → " "$i"; apply 7 "$i"; done
say "접수번호가 겹치지 않고 바로 나옴 (F2). 검증 진행을 지켜봄..."
wait_ev "$T1" "CONFIRMED" 300 was1 was2 was3
echo
ev "$T1" "VERIFY_STARTED|TURN_PASSED|CONFIRMED" was1 was2 was3 | grep "listing=7" \
  | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//"
APP=$(ev "$T1" "CONFIRMED" was1 was2 was3 | grep "listing=7" | grep -oE "app=[0-9]+" | head -1 | cut -d= -f2)
echo
say "탈락이 이어질수록 미리 검증하는 인원(K = 2 + 연속 탈락 수)이 늘어남"
[ -n "$APP" ] && echo -e "${G}확정 화면 → http://localhost:8088/result.html?id=$APP${N}"
curl -s -X POST "$MOCK/admin/fail-rate?value=0" >/dev/null
next

# ---------------------------------------------------------------
title "2단계: 세트 1 무상태 확정 서버 다중화 (WAS 2 강제 종료)"
docker compose kill was2
T2=$(now)
for i in $(seq 21 30); do printf "신청 %2d → " "$i"; apply 2 "$i"; done
say "죽은 WAS 2로 간 판정은 다시 보내서 WAS 1·3이 확정해야 함..."
wait_ev "$T2" "CONFIRMED" 180 was1 was3
sleep 5
echo
ev "$T2" "VERDICT_RESENT|CONFIRM_DONE|CONFIRMED|VERDICT_SEND_FAILED" was1 was3 | grep "listing=2" \
  | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//" | tail -15
F=$(ev "$T2" "VERDICT_SEND_FAILED" was1 was3 | wc -l)
echo -e "${G}VERDICT_SEND_FAILED(전송 실패): ${F}건${N}"
say "WAS 2를 다시 켬"
docker compose up -d --no-deps was2
next

# ---------------------------------------------------------------
title "3단계: 세트 2 등기부 업체 장애 → 보류 → 복구 (매물 3)"
curl -s -X POST "$MOCK/admin/registry/down" >/dev/null
say "Mock: 등기부 업체 장애(down)"
T3=$(now)
for i in $(seq 41 43); do printf "신청 %2d → " "$i"; apply 3 "$i"; done
say "차단기가 열리고 요청이 보류되는지 확인..."
wait_ev "$T3" "BREAKER_OPEN" 60 gateway
for k in 1 2 3 4 5; do echo "보류 중인 등기부 요청: $(pending)건"; sleep 2; done
ev "$T3" "BREAKER_(OPEN|CLOSED)" gateway | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//" | tail -2
next
curl -s -X POST "$MOCK/admin/registry/up?errorRate=0" >/dev/null
say "Mock: 등기부 업체 복구(up) → 보류한 요청을 차례대로 다시 보냄"
T3b=$(now)
wait_ev "$T3b" "BREAKER_CLOSED" 120 gateway
echo "보류 중인 등기부 요청: $(pending)건"
wait_ev "$T3" "CONFIRMED" 120 was1 was2 was3
echo
ev "$T3" "BREAKER_(OPEN|CLOSED)" gateway | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//" | tail -2
ev "$T3" "CONFIRMED|CONFIRM_DONE" was1 was2 was3 | grep "listing=3" | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//" | tail -3
next

# ---------------------------------------------------------------
title "4단계: 세트 4 설정만 바꿔 검증 단계 추가 (재시작 없음)"
cp config/validators.yaml /tmp/validators.yaml.bak
say "지금 검증 단계:"; grep -oE "name: [a-zA-Z]+" config/validators.yaml
T4=$(now)
echo '  - { name: identityRecheck, url: "http://mock:8080/verify/identity", dependsOn: registry, passRule: "result == OK", sinceVersion: 1 }' >> config/validators.yaml
say "validators.yaml에 identityRecheck 단계 한 줄 추가 (코드 수정·재시작 없음)"
tail -2 config/validators.yaml
say "WAS가 설정을 다시 읽는지 확인..."
if wait_ev "$T4" "CONFIG_RELOADED" 60 was1 was2 was3; then
  echo; ev "$T4" "CONFIG_RELOADED" was1 was2 was3 | sed -E 's/ at=[0-9]+//'
  printf "신청 → "; apply 4 51
  sleep 15
  ev "$T4" "VERIFY_STARTED|VERDICT_SAVED|CONFIRMED" was1 was2 was3 | grep "listing=4" | sort -t= -k2,2n | sed -E "s/ at=[0-9]+//" | tail -3
fi
cp /tmp/validators.yaml.bak config/validators.yaml
say "(시연이 끝나 설정 파일은 원래대로 되돌림)"

title "시연 끝"

