#!/usr/bin/env bash
# 01:00에 한 번만: Mock 서버 결과 가져오기 → 측정마다 표·그래프 → TestCase 비교표에 넣을 숫자 출력
#   bash infra/aws_finish.sh
. "$(dirname "$0")/common.sh"
load_outputs
set +e
echo "== 1) 진행 상태"
rsh "$PUB_MOCK" 'tail -n 4 ~/results/progress.log'
echo
echo "== 2) 결과 가져오기"
DEST=$ROOT/docs/results/aws_$(date +%m%d_%H%M)
mkdir -p "$DEST"
rsh "$PUB_MOCK" 'cd ~ && tar -czf /tmp/results.tar.gz results'
rcp ec2-user@"$PUB_MOCK":/tmp/results.tar.gz "$TMP/results.tar.gz"
tar -xzf "$TMP/results.tar.gz" -C "$DEST" --strip-components=1
echo "   → $DEST"
PY=python; command -v python >/dev/null 2>&1 || PY=python3
cd "$ROOT"; REL=docs/results/$(basename "$DEST")
echo
echo "== 3) 표·그래프 (이번 연속 측정분)"
for f in $(ls "$REL"/qas1_pause_aws_*.csv 2>/dev/null | sort | tail -1) \
         $(ls "$REL"/qas1_kill_aws_*.csv 2>/dev/null | sort | tail -1); do
  echo "--- $(basename "$f")"
  $PY test/analyze.py "$f" | sed -n '3p'
done
for f in $(ls "$REL"/qas2_aws_*.csv 2>/dev/null | sort | tail -1); do
  echo "--- $(basename "$f")"
  $PY test/analyze_qas2.py "$f" | head -5
done
echo
echo "== 4) 다음: git add docs/results && git commit -m \"AWS results\" && git push  → 그다음 bash infra/destroy.sh"
