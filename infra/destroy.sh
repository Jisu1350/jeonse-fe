#!/usr/bin/env bash
# =============================================================================
# infra/destroy.sh — create.sh가 만든 것을 전부 지우기 (지시서 12-3)
#   실행: bash infra/destroy.sh      미리보기: DRY_RUN=1 bash infra/destroy.sh
#
# 지우는 리소스 (create.sh 목록과 같음)
# | EC2 8대        | 태그 Project=jeonse-fe 인 인스턴스 (EBS 루트 볼륨은 종료 시 같이 삭제) |
# | ALB 2개        | jeonse-alb-ext, jeonse-alb-int (리스너·규칙 포함) |
# | 대상 그룹 2개  | tg-fg, tg-was |
# | RDS            | jeonse-db (최종 스냅샷 없이, 자동 백업 삭제), DB 서브넷 그룹 jeonse-db-subnets |
# | S3             | jeonse-fe-config-* (비운 뒤 삭제) |
# | IAM            | jeonse-ec2-role, jeonse-ec2-profile |
# | 보안 그룹 8개  | sg-alb-ext sg-fg sg-sso sg-was sg-alb-int sg-gw sg-mock sg-rds |
# (키 페어 jeonse-key는 요금이 없어 남겨 둠)
# 마지막에 남은 EC2·RDS·ALB·EBS·탄력적 IP·스냅샷 수를 출력 → 모두 0이어야 함
# =============================================================================
. "$(dirname "$0")/common.sh"
set +e    # 지우기는 하나가 실패해도 계속

log "== 1) EC2 종료"
IDS=$(aws_ ec2 describe-instances --filters Name=tag:Project,Values=$PROJECT Name=instance-state-name,Values=pending,running,stopping,stopped \
      --query "Reservations[].Instances[].InstanceId" --output text)
if [ -n "$IDS" ]; then run ec2 terminate-instances --instance-ids $IDS >/dev/null; log "   종료 요청: $IDS"; fi

log "== 2) RDS 삭제 요청 (최종 스냅샷 없음)"
if aws rds describe-db-instances --db-instance-identifier jeonse-db >/dev/null 2>&1; then
  run rds delete-db-instance --db-instance-identifier jeonse-db --skip-final-snapshot --delete-automated-backups >/dev/null
  log "   jeonse-db 삭제 요청 (5~10분)"
fi

log "== 3) ALB 2개, 대상 그룹 2개"
for n in jeonse-alb-ext jeonse-alb-int; do
  arn=$(aws_ elbv2 describe-load-balancers --names $n --query "LoadBalancers[0].LoadBalancerArn" --output text 2>/dev/null)
  if [ -n "$arn" ] && [ "$arn" != "None" ]; then run elbv2 delete-load-balancer --load-balancer-arn "$arn" >/dev/null; log "   $n 삭제"; fi
done
[ "${DRY_RUN:-0}" = 1 ] || sleep 20
for n in tg-fg tg-was; do
  arn=$(aws_ elbv2 describe-target-groups --names $n --query "TargetGroups[0].TargetGroupArn" --output text 2>/dev/null)
  if [ -n "$arn" ] && [ "$arn" != "None" ]; then
    for i in 1 2 3 4 5 6; do run elbv2 delete-target-group --target-group-arn "$arn" >/dev/null 2>&1 && break; sleep 10; done
    log "   $n 삭제"
  fi
done

log "== 4) S3 버킷 비우고 삭제"
for b in $(aws_ s3api list-buckets --query "Buckets[?starts_with(Name,'jeonse-fe-config-')].Name" --output text); do
  if [ "${DRY_RUN:-0}" = 1 ]; then echo "  [DRY_RUN] aws s3 rb s3://$b --force" >&2; else aws s3 rb "s3://$b" --force >/dev/null; fi
  log "   $b 삭제"
done

log "== 5) EC2가 다 꺼질 때까지 기다림"
[ -n "$IDS" ] && [ "${DRY_RUN:-0}" != 1 ] && aws ec2 wait instance-terminated --instance-ids $IDS

log "== 6) IAM 역할·프로필"
if aws iam get-instance-profile --instance-profile-name jeonse-ec2-profile >/dev/null 2>&1; then
  run iam remove-role-from-instance-profile --instance-profile-name jeonse-ec2-profile --role-name jeonse-ec2-role >/dev/null
  run iam delete-instance-profile --instance-profile-name jeonse-ec2-profile >/dev/null
fi
if aws iam get-role --role-name jeonse-ec2-role >/dev/null 2>&1; then
  run iam delete-role-policy --role-name jeonse-ec2-role --policy-name jeonse-s3 >/dev/null
  run iam delete-role --role-name jeonse-ec2-role >/dev/null
  log "   jeonse-ec2-role 삭제"
fi

log "== 7) RDS가 다 지워질 때까지 기다림 (이 창은 그대로 두세요)"
if [ "${DRY_RUN:-0}" != 1 ] && aws rds describe-db-instances --db-instance-identifier jeonse-db >/dev/null 2>&1; then
  aws rds wait db-instance-deleted --db-instance-identifier jeonse-db || aws rds wait db-instance-deleted --db-instance-identifier jeonse-db
fi
run rds delete-db-subnet-group --db-subnet-group-name jeonse-db-subnets >/dev/null 2>&1

log "== 8) 보안 그룹 (서로 참조하므로 규칙부터 비우고 삭제, 네트워크 인터페이스가 풀릴 때까지 재시도)"
VPC=$(aws_ ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)
SGS=$(aws_ ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=tag:Project,Values=$PROJECT --query "SecurityGroups[].GroupId" --output text)
for sg in $SGS; do
  perms=$(aws_ ec2 describe-security-groups --group-ids $sg --query "SecurityGroups[0].IpPermissions" --output json)
  if [ "$perms" != "[]" ] && [ "${DRY_RUN:-0}" != 1 ]; then
    echo "$perms" > "$TMP/perms.json"
    aws ec2 revoke-security-group-ingress --group-id $sg --ip-permissions file://infra/.tmp/perms.json >/dev/null 2>&1
  fi
done
for sg in $SGS; do
  for i in $(seq 1 12); do run ec2 delete-security-group --group-id $sg >/dev/null 2>&1 && { log "   $sg 삭제"; break; }; sleep 10; done
done

log "== 9) 남은 것 확인 (모두 0이어야 함)"
c() { echo "$1" | wc -w | tr -d ' '; }
EC2_LEFT=$(aws_ ec2 describe-instances --filters Name=tag:Project,Values=$PROJECT Name=instance-state-name,Values=pending,running,stopping,stopped --query "Reservations[].Instances[].InstanceId" --output text)
RDS_LEFT=$(aws_ rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier" --output text)
ALB_LEFT=$(aws_ elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerName" --output text)
EBS_LEFT=$(aws_ ec2 describe-volumes --filters Name=tag:Project,Values=$PROJECT --query "Volumes[].VolumeId" --output text)
EIP_LEFT=$(aws_ ec2 describe-addresses --query "Addresses[].PublicIp" --output text)
SNAP_LEFT=$(aws_ ec2 describe-snapshots --owner-ids self --query "Snapshots[].SnapshotId" --output text)
RSNAP_LEFT=$(aws_ rds describe-db-snapshots --query "DBSnapshots[].DBSnapshotIdentifier" --output text)
echo "-----------------------------------------"
echo " EC2 (jeonse-fe)    : $(c "$EC2_LEFT")"
echo " RDS                : $(c "$RDS_LEFT")"
echo " ALB                : $(c "$ALB_LEFT")"
echo " EBS (jeonse-fe)    : $(c "$EBS_LEFT")"
echo " 탄력적 IP          : $(c "$EIP_LEFT")"
echo " EBS 스냅샷         : $(c "$SNAP_LEFT")"
echo " RDS 스냅샷         : $(c "$RSNAP_LEFT")"
echo "-----------------------------------------"
echo "콘솔에서도 확인: EC2(인스턴스·볼륨·탄력적 IP·스냅샷), RDS, 로드 밸런서 — 리전 서울"
[ "${DRY_RUN:-0}" = 1 ] || rm -f "$OUT"
