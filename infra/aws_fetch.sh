#!/usr/bin/env bash
# Mock 서버의 ~/results 를 내 PC의 docs/results/aws_<시각>/ 로 복사
. "$(dirname "$0")/common.sh"
load_outputs
DEST=$ROOT/docs/results/aws_$(date +%m%d_%H%M)
mkdir -p "$DEST"
rsh "$PUB_MOCK" 'cd ~ && tar -czf /tmp/results.tar.gz results'
rcp ec2-user@"$PUB_MOCK":/tmp/results.tar.gz "$TMP/results.tar.gz"
tar -xzf "$TMP/results.tar.gz" -C "$DEST" --strip-components=1
echo "가져옴 → $DEST"; ls -la "$DEST"
