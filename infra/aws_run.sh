#!/usr/bin/env bash
# Mock 서버(Test Node) 안에서 측정을 nohup으로 차례대로 실행 → 내 PC가 꺼지거나 와이파이가 끊겨도 계속 돎
#   bash infra/aws_run.sh "qas1:kill:20"
#   bash infra/aws_run.sh "qas1:pause:20" "qas2:10"
# 진행 로그: Mock 서버 ~/results/progress.log  (보기: bash infra/aws_status.sh)
. "$(dirname "$0")/common.sh"
load_outputs
[ $# -ge 1 ] || { echo '예: bash infra/aws_run.sh "qas1:pause:20" "qas2:10"' >&2; exit 1; }
JOBS="$*"
cat > "$TMP/run_jobs.sh" <<'R'
#!/bin/bash
# Mock 서버에서 실행됨
cd ~/jeonse
set -a; . ~/outputs.env; set +a
export TARGET=aws RESULTS_DIR=~/results
P=~/results/progress.log
for job in "$@"; do
  IFS=: read -r kind a b <<<"$job"
  case "$kind" in
    qas1) n=$b; echo "$(date '+%F %T') START qas1 fault=$a runs=$n" >> $P
          FAULT=$a bash test/qas1_run.sh "$n" >> ~/results/qas1_${a}.log 2>&1; rc=$? ;;
    qas2) n=$a; echo "$(date '+%F %T') START qas2 runs=$n" >> $P
          bash test/qas2_run.sh "$n" >> ~/results/qas2.log 2>&1; rc=$? ;;
    *)    echo "$(date '+%F %T') 알 수 없는 작업 $job" >> $P; continue ;;
  esac
  echo "$(date '+%F %T') END $job rc=$rc" >> $P
done
echo "$(date '+%F %T') ALL DONE" >> $P
R
rcp "$TMP/run_jobs.sh" ec2-user@"$PUB_MOCK":/home/ec2-user/run_jobs.sh
rsh "$PUB_MOCK" "chmod +x ~/run_jobs.sh; mkdir -p ~/results; nohup ~/run_jobs.sh $JOBS > ~/results/run_jobs.out 2>&1 < /dev/null & echo \"시작함 (Mock 서버 pid \$!): $JOBS\""
echo "진행 보기: bash infra/aws_status.sh"
