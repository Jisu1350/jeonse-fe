#!/usr/bin/env bash
# Mock 서버의 측정 진행 로그 마지막 10줄
. "$(dirname "$0")/common.sh"
load_outputs
rsh "$PUB_MOCK" 'tail -n 10 ~/results/progress.log 2>/dev/null || echo "아직 progress.log 없음"; echo; ls -la ~/results | tail -n +2'
