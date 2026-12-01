#!/usr/bin/env bash
# 장애 주입 (지시서 12-4 끝): bash infra/fault.sh <was번호 1|2|3> kill|pause|resume|start
#   kill  = SIGKILL (프로세스가 죽음)      pause  = SIGSTOP (멈춰서 응답만 없음)
#   resume= SIGCONT                         start  = systemctl start (kill 뒤 다시 켜기)
# Mock 서버(Test Node)에서 실행하면 사설 IP로, 내 PC에서 실행하면 공인 IP로 WAS에 접속
set -eu
N=${1:?was 번호 1|2|3}; ACT=${2:?kill|pause|resume|start}
if [ -f "$HOME/outputs.env" ] && grep -q '^ON_MOCK=1' "$HOME/outputs.env"; then
  . "$HOME/outputs.env"; H=$(eval echo "\$PRIV_WAS$N"); KEY=$HOME/.ssh/jeonse-key.pem
else
  ROOT=$(cd "$(dirname "$0")/.." && pwd); . "$ROOT/infra/outputs.env"; H=$(eval echo "\$PUB_WAS$N"); KEY=${KEY_FILE:-$HOME/.ssh/jeonse-key.pem}
fi
case "$ACT" in
  kill)   CMD="sudo systemctl kill -s SIGKILL jeonse-was" ;;
  pause)  CMD="sudo systemctl kill -s SIGSTOP jeonse-was" ;;
  resume) CMD="sudo systemctl kill -s SIGCONT jeonse-was" ;;
  start)  CMD="sudo systemctl start jeonse-was" ;;
  *) echo "kill|pause|resume|start" >&2; exit 1 ;;
esac
ssh -i "$KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR ec2-user@"$H" "$CMD"
echo "EVENT FAULT at=$(date +%s%3N) was=was$N action=$ACT host=$H"
