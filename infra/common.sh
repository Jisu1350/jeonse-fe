#!/usr/bin/env bash
# infra/*.sh 공통 (Windows Git Bash / Mac / Linux)
set -euo pipefail
shopt -s inherit_errexit 2>/dev/null || true   # $(...) 안의 실패도 스크립트를 멈추게
export MSYS_NO_PATHCONV=1          # Git Bash가 /apply.html 같은 인자를 C:/Program Files/... 로 바꾸지 않게
export AWS_PAGER=""
REGION=${REGION:-ap-northeast-2}
export AWS_DEFAULT_REGION=$REGION
PROJECT=jeonse-fe
KEY_NAME=${KEY_NAME:-jeonse-key}
KEY_FILE=${KEY_FILE:-$HOME/.ssh/jeonse-key.pem}
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT=$ROOT/infra/outputs.env
TMP=$ROOT/infra/.tmp
mkdir -p "$TMP"

# Windows용 aws.exe는 줄 끝에 \r을 붙이므로 지움
aws_() { aws "$@" | tr -d '\r'; }

# 만들기·지우기 명령: DRY_RUN=1이면 실행하지 않고 출력만
run() {
  if [ "${DRY_RUN:-0}" = 1 ]; then
    echo "  [DRY_RUN] aws $*" >&2
    echo "dry-${RANDOM}"
  else
    aws "$@" | tr -d '\r'
  fi
}

# Windows용 aws.exe에 넘길 파일 경로 (Git Bash의 /c/dev/... → C:\dev\...)
wp() { if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else echo "$1"; fi; }

log() { echo "[$(date +%H:%M:%S)] $*" >&2; }

# outputs.env 읽기/쓰기
load_outputs() { [ -f "$OUT" ] && . "$OUT" || true; }
put() {   # put KEY VALUE
  [ "${DRY_RUN:-0}" = 1 ] && return 0
  touch "$OUT"
  grep -v "^$1=" "$OUT" > "$OUT.tmp" || true
  echo "$1=$2" >> "$OUT.tmp"
  mv "$OUT.tmp" "$OUT"
}

SSH_OPTS="-i $KEY_FILE -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"
rsh() { local host=$1; shift; ssh $SSH_OPTS ec2-user@"$host" "$@"; }
rcp() { scp $SSH_OPTS "$@"; }
