#!/usr/bin/env bash
# =============================================================================
# infra/create.sh — 배치도(Allocation View) 그대로 AWS에 만들기 (지시서 12장)
#   실행:  bash infra/create.sh            (Git Bash, 저장소 맨 위 폴더에서)
#   미리보기: DRY_RUN=1 bash infra/create.sh   (아무것도 만들지 않고 할 일만 출력)
#   이미 있는 것은 건너뜀 (다시 실행해도 안전). 결과 주소·IP는 infra/outputs.env (Git 제외)
#
# 만드는 리소스 (리전 ap-northeast-2, 기본 VPC, 가용영역 2a·2c, 모두 태그 Project=jeonse-fe)
# | 배치도                  | AWS 리소스 (이름)                      | 사양                                  |
# |-------------------------|----------------------------------------|---------------------------------------|
# | External L4             | ALB internet-facing (jeonse-alb-ext)   | HTTP 80 → tg-fg (FG 2대:80, /apply.html) |
# | Front Gateway 서버 1·2  | EC2 jeonse-fg1(2a), jeonse-fg2(2c)     | t3.small, Amazon Linux 2023, Nginx    |
# | SSO 서버                | EC2 jeonse-sso(2a)                     | t3.small, Java 17 (Keycloak은 이번엔 미배포) |
# | WAS 서버 1·2·3          | EC2 jeonse-was1(2a) was2(2c) was3(2a)  | t3.medium, Java 17                    |
# | Internal L4             | ALB internal (jeonse-alb-int)          | /internal/* → tg-was (WAS 3대:8080)   |
# |                         |   tg-was 헬스체크                       | /actuator/health 5초, 정상2 비정상2, 타임아웃2초, 등록취소 5초 |
# | External Gateway 서버   | EC2 jeonse-gw(2a)                      | t3.small, Java 17                     |
# | DB 주·예비              | RDS jeonse-db                          | MySQL 8.4 최신 마이너, db.t3.medium, Multi-AZ, gp3 20GB, DB jeonse, 퍼블릭 OFF, 삭제방지 OFF, 백업 0일 |
# | 설정 저장소             | S3 jeonse-fe-config-<무작위>           | validators.yaml, policy.yaml (+배포용 jar) |
# | (테스트) Mock 서버      | EC2 jeonse-mock(2a) = Test Node        | t3.micro, Java 17, mysql 클라이언트, python3 |
# | IAM                     | 역할 jeonse-ec2-role + 프로필 jeonse-ec2-profile | 위 버킷 Get/Put만 (지시서는 WAS만·Get만 → jar 배포 때문에 모든 EC2·Put 추가) |
# | 보안 그룹               | sg-alb-ext sg-fg sg-sso sg-was sg-alb-int sg-gw sg-mock sg-rds (지시서 12-2) |
#
# 비밀번호: 환경 변수 DB_PASSWORD. 없으면 무작위로 만들어 infra/secrets.env(Git 제외)에 저장.
# =============================================================================
. "$(dirname "$0")/common.sh"
SECRETS=$ROOT/infra/secrets.env

log "== 0) 확인: 계정, 예산"
ACCOUNT=$(aws_ sts get-caller-identity --query Account --output text)
log "   계정 $ACCOUNT, 리전 $REGION, DRY_RUN=${DRY_RUN:-0}"
NB=$(aws_ budgets describe-budgets --account-id "$ACCOUNT" --query "length(Budgets)" --output text 2>/dev/null || echo 0)
if [ "${NB:-0}" = "0" ] || [ "$NB" = "None" ]; then
  echo "!! AWS 예산(Budgets)이 없습니다. Billing → Budgets에서 예산 알림을 먼저 만드세요. 멈춥니다." >&2
  exit 1
fi
log "   예산 ${NB}개 있음"
aws_ ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null || { echo "!! 키 페어 $KEY_NAME 없음" >&2; exit 1; }
[ -f "$KEY_FILE" ] || { echo "!! 키 파일 $KEY_FILE 없음" >&2; exit 1; }

if [ -z "${DB_PASSWORD:-}" ]; then
  if [ -f "$SECRETS" ]; then . "$SECRETS"; fi
fi
if [ -z "${DB_PASSWORD:-}" ]; then
  DB_PASSWORD="Jf$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 20 || true)"
  [ "${DRY_RUN:-0}" = 1 ] || { echo "DB_PASSWORD=$DB_PASSWORD" > "$SECRETS"; log "   DB 비밀번호를 만들어 infra/secrets.env에 저장 (Git 제외)"; }
fi

MYIP=$(curl -s https://checkip.amazonaws.com | tr -d '\r\n')
log "   내 IP $MYIP (SSH 22번은 이 IP만 허용)"
put REGION "$REGION"; put ACCOUNT "$ACCOUNT"; put MYIP "$MYIP"

log "== 1) 기본 VPC, 서브넷(2a·2c), AMI"
VPC=$(aws_ ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)
SUB_A=$(aws_ ec2 describe-subnets --filters Name=vpc-id,Values=$VPC Name=availability-zone,Values=${REGION}a Name=default-for-az,Values=true --query "Subnets[0].SubnetId" --output text)
SUB_C=$(aws_ ec2 describe-subnets --filters Name=vpc-id,Values=$VPC Name=availability-zone,Values=${REGION}c Name=default-for-az,Values=true --query "Subnets[0].SubnetId" --output text)
ALL_SUBS=$(aws_ ec2 describe-subnets --filters Name=vpc-id,Values=$VPC Name=default-for-az,Values=true --query "Subnets[].SubnetId" --output text)
AMI=$(aws_ ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)
log "   VPC $VPC, 2a $SUB_A, 2c $SUB_C, AMI $AMI"
put VPC "$VPC"

log "== 2) RDS 먼저 시작 (15~20분 걸려서 기다리는 동안 나머지를 만듦)"
ensure_sg() {   # ensure_sg 이름 → id   (AWS는 그룹 이름이 sg-로 시작하면 거부 → 그룹 이름은 jeonse-xxx, Name 태그는 지시서대로 sg-xxx)
  local id gname="jeonse-${1#sg-}"
  id=$(aws_ ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values=$gname --query "SecurityGroups[0].GroupId" --output text)
  if [ "$id" = "None" ] || [ -z "$id" ]; then
    id=$(run ec2 create-security-group --group-name "$gname" --description "jeonse-fe $1" --vpc-id "$VPC" \
         --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=$PROJECT},{Key=Name,Value=$1}]" --query GroupId --output text)
    log "   보안 그룹 $1 만듦 $id"
  else
    log "   보안 그룹 $1 있음 $id"
  fi
  echo "$id"
}
allow_sg() {    # allow_sg 대상SG 포트 출발SG
  [ "${DRY_RUN:-0}" = 1 ] && { echo "  [DRY_RUN] 허용: $1 :$2 ← $3" >&2; return 0; }
  aws ec2 authorize-security-group-ingress --group-id "$1" --protocol tcp --port "$2" --source-group "$3" >/dev/null 2>&1 || true
}
allow_cidr() {  # allow_cidr 대상SG 포트 CIDR
  [ "${DRY_RUN:-0}" = 1 ] && { echo "  [DRY_RUN] 허용: $1 :$2 ← $3" >&2; return 0; }
  aws ec2 authorize-security-group-ingress --group-id "$1" --protocol tcp --port "$2" --cidr "$3" >/dev/null 2>&1 || true
}

SG_ALB_EXT=$(ensure_sg sg-alb-ext); SG_FG=$(ensure_sg sg-fg); SG_SSO=$(ensure_sg sg-sso); SG_WAS=$(ensure_sg sg-was)
SG_ALB_INT=$(ensure_sg sg-alb-int); SG_GW=$(ensure_sg sg-gw); SG_MOCK=$(ensure_sg sg-mock); SG_RDS=$(ensure_sg sg-rds)
for v in SG_ALB_EXT SG_FG SG_SSO SG_WAS SG_ALB_INT SG_GW SG_MOCK SG_RDS; do
  case "${!v}" in sg-*|dry-*) ;; *) echo "!! 보안 그룹 $v 를 만들지 못함. 멈춥니다." >&2; exit 1;; esac
done
allow_cidr $SG_ALB_EXT 80 0.0.0.0/0
allow_sg $SG_FG 80 $SG_ALB_EXT;  allow_cidr $SG_FG 22 $MYIP/32
allow_sg $SG_SSO 8080 $SG_FG;    allow_cidr $SG_SSO 22 $MYIP/32
allow_sg $SG_WAS 8080 $SG_FG; allow_sg $SG_WAS 8080 $SG_ALB_INT; allow_sg $SG_WAS 8080 $SG_MOCK
allow_cidr $SG_WAS 22 $MYIP/32;  allow_sg $SG_WAS 22 $SG_MOCK          # Mock(Test Node)에서 장애 주입(fault.sh)
allow_sg $SG_ALB_INT 80 $SG_WAS; allow_sg $SG_ALB_INT 80 $SG_GW; allow_sg $SG_ALB_INT 80 $SG_MOCK
allow_sg $SG_GW 8080 $SG_WAS;    allow_sg $SG_GW 8080 $SG_MOCK; allow_cidr $SG_GW 22 $MYIP/32
allow_sg $SG_MOCK 8080 $SG_WAS;  allow_sg $SG_MOCK 8080 $SG_GW; allow_cidr $SG_MOCK 22 $MYIP/32
allow_sg $SG_RDS 3306 $SG_WAS;   allow_sg $SG_RDS 3306 $SG_GW;  allow_sg $SG_RDS 3306 $SG_MOCK
put SG_WAS "$SG_WAS"; put SG_MOCK "$SG_MOCK"

if aws rds describe-db-subnet-groups --db-subnet-group-name jeonse-db-subnets >/dev/null 2>&1; then
  log "   DB 서브넷 그룹 있음"
else
  run rds create-db-subnet-group --db-subnet-group-name jeonse-db-subnets --db-subnet-group-description "jeonse-fe" \
      --subnet-ids $ALL_SUBS --tags Key=Project,Value=$PROJECT >/dev/null
  log "   DB 서브넷 그룹 만듦"
fi
if aws rds describe-db-instances --db-instance-identifier jeonse-db >/dev/null 2>&1; then
  log "   RDS jeonse-db 있음"
else
  MYSQL_VER=$(aws_ rds describe-db-engine-versions --engine mysql --query "DBEngineVersions[?starts_with(EngineVersion,'8.4.')].EngineVersion" --output text | tr '\t' '\n' | sort -V | tail -1)
  log "   MySQL 최신 8.4 마이너: $MYSQL_VER"
  put MYSQL_VER "$MYSQL_VER"
  run rds create-db-instance --db-instance-identifier jeonse-db --engine mysql --engine-version "$MYSQL_VER" \
      --db-instance-class db.t3.medium --multi-az --allocated-storage 20 --storage-type gp3 \
      --db-name jeonse --master-username jeonse --master-user-password "$DB_PASSWORD" \
      --no-publicly-accessible --vpc-security-group-ids $SG_RDS --db-subnet-group-name jeonse-db-subnets \
      --backup-retention-period 0 --no-deletion-protection --no-auto-minor-version-upgrade \
      --tags Key=Project,Value=$PROJECT >/dev/null
  log "   RDS jeonse-db 만들기 시작 (Multi-AZ, 15~20분)"
fi

log "== 3) S3 버킷, IAM 역할"
BUCKET=$(aws_ s3api list-buckets --query "Buckets[?starts_with(Name,'jeonse-fe-config-')].Name | [0]" --output text)
if [ "$BUCKET" = "None" ] || [ -z "$BUCKET" ]; then
  BUCKET="jeonse-fe-config-$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 8 || true)"
  run s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint=$REGION >/dev/null
  log "   S3 $BUCKET 만듦"
else
  log "   S3 $BUCKET 있음"
fi
put BUCKET "$BUCKET"

cat > "$TMP/trust.json" <<'J'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}
J
NEW_IAM=0
if ! aws iam get-role --role-name jeonse-ec2-role >/dev/null 2>&1; then
  run iam create-role --role-name jeonse-ec2-role --assume-role-policy-document file://infra/.tmp/trust.json --tags Key=Project,Value=$PROJECT >/dev/null
  NEW_IAM=1; log "   IAM 역할 만듦"
fi
if ! aws iam get-instance-profile --instance-profile-name jeonse-ec2-profile >/dev/null 2>&1; then
  run iam create-instance-profile --instance-profile-name jeonse-ec2-profile >/dev/null
  NEW_IAM=1; log "   인스턴스 프로필 만듦"
fi
if [ "$(aws_ iam get-instance-profile --instance-profile-name jeonse-ec2-profile --query "length(InstanceProfile.Roles)" --output text 2>/dev/null || echo 0)" = "0" ]; then
  run iam add-role-to-instance-profile --instance-profile-name jeonse-ec2-profile --role-name jeonse-ec2-role >/dev/null
  NEW_IAM=1
fi
if [ $NEW_IAM = 1 ] && [ "${DRY_RUN:-0}" != 1 ]; then log "   IAM 반영까지 15초 기다림"; sleep 15; fi
cat > "$TMP/s3policy.json" <<J
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:GetObject","s3:PutObject"],"Resource":"arn:aws:s3:::$BUCKET/*"}]}
J
run iam put-role-policy --role-name jeonse-ec2-role --policy-name jeonse-s3 --policy-document file://infra/.tmp/s3policy.json >/dev/null

log "== 4) EC2 8대"
cat > "$TMP/ud_java.sh" <<'U'
#!/bin/bash
dnf install -y java-17-amazon-corretto-devel
mkdir -p /opt/jeonse /var/log/jeonse && chown ec2-user /opt/jeonse /var/log/jeonse
U
cat > "$TMP/ud_fg.sh" <<'U'
#!/bin/bash
dnf install -y nginx
mkdir -p /usr/share/nginx/html && echo ok > /usr/share/nginx/html/apply.html
systemctl enable --now nginx
U
cat > "$TMP/ud_mock.sh" <<'U'
#!/bin/bash
dnf install -y java-17-amazon-corretto-devel python3
rpm --import https://repo.mysql.com/RPM-GPG-KEY-mysql-2023 || true
dnf install -y https://dev.mysql.com/get/mysql84-community-release-el9-1.noarch.rpm && dnf install -y mysql-community-client || dnf install -y mariadb105
mkdir -p /opt/jeonse /var/log/jeonse && chown ec2-user /opt/jeonse /var/log/jeonse
mkdir -p /home/ec2-user/results && chown ec2-user /home/ec2-user/results
U

ensure_ec2() {  # ensure_ec2 이름 서브넷 타입 SG userdata → 인스턴스 id
  local id
  id=$(aws_ ec2 describe-instances --filters Name=tag:Name,Values=$1 Name=instance-state-name,Values=pending,running,stopping,stopped \
       --query "Reservations[].Instances[].InstanceId" --output text)
  if [ "${DRY_RUN:-0}" = 1 ] && { [ -z "$id" ] || [ "$id" = "None" ]; }; then
    run ec2 run-instances --instance-type "$3" --subnet-id "$2" --security-group-ids "$4" --user-data "file://infra/.tmp/$5" --tag Name=$1 >/dev/null
    echo "dry-$1"; return 0
  fi
  if [ -z "$id" ] || [ "$id" = "None" ]; then
    local tries=0
    while :; do
      id=$(run ec2 run-instances --image-id "$AMI" --instance-type "$3" --key-name "$KEY_NAME" --subnet-id "$2" \
           --security-group-ids "$4" --iam-instance-profile Name=jeonse-ec2-profile --user-data "file://infra/.tmp/$5" \
           --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$1},{Key=Project,Value=$PROJECT}]" \
                                "ResourceType=volume,Tags=[{Key=Name,Value=$1},{Key=Project,Value=$PROJECT}]" \
           --query "Instances[0].InstanceId" --output text 2>"$TMP/err.txt") && break
      tries=$((tries+1)); [ $tries -ge 4 ] && { cat "$TMP/err.txt" >&2; exit 1; }
      log "   $1 다시 시도 ($(head -c 120 "$TMP/err.txt"))"; sleep 10
    done
    log "   EC2 $1 ($3) 만듦 $id"
  else
    log "   EC2 $1 있음 $id"
  fi
  echo "$id"
}
I_FG1=$(ensure_ec2 jeonse-fg1 $SUB_A t3.small $SG_FG ud_fg.sh)
I_FG2=$(ensure_ec2 jeonse-fg2 $SUB_C t3.small $SG_FG ud_fg.sh)
I_SSO=$(ensure_ec2 jeonse-sso $SUB_A t3.small $SG_SSO ud_java.sh)
I_WAS1=$(ensure_ec2 jeonse-was1 $SUB_A t3.medium $SG_WAS ud_java.sh)
I_WAS2=$(ensure_ec2 jeonse-was2 $SUB_C t3.medium $SG_WAS ud_java.sh)
I_WAS3=$(ensure_ec2 jeonse-was3 $SUB_A t3.medium $SG_WAS ud_java.sh)
I_GW=$(ensure_ec2 jeonse-gw $SUB_A t3.small $SG_GW ud_java.sh)
I_MOCK=$(ensure_ec2 jeonse-mock $SUB_A t3.micro $SG_MOCK ud_mock.sh)

log "== 5) 로드 밸런서 2개, 대상 그룹 2개"
ensure_tg() {   # ensure_tg 이름 포트 헬스경로 → arn
  local arn
  arn=$(aws_ elbv2 describe-target-groups --names "$1" --query "TargetGroups[0].TargetGroupArn" --output text 2>/dev/null || true)
  if [ -z "$arn" ] || [ "$arn" = "None" ]; then
    arn=$(run elbv2 create-target-group --name "$1" --protocol HTTP --port "$2" --vpc-id "$VPC" --target-type instance \
          --health-check-path "$3" --health-check-interval-seconds 5 --health-check-timeout-seconds 2 \
          --healthy-threshold-count 2 --unhealthy-threshold-count 2 --tags Key=Project,Value=$PROJECT \
          --query "TargetGroups[0].TargetGroupArn" --output text)
    run elbv2 modify-target-group-attributes --target-group-arn "$arn" --attributes Key=deregistration_delay.timeout_seconds,Value=5 >/dev/null
    log "   대상 그룹 $1 만듦"
  else
    log "   대상 그룹 $1 있음"
  fi
  echo "$arn"
}
ensure_alb() {  # ensure_alb 이름 scheme SG → arn
  local arn
  arn=$(aws_ elbv2 describe-load-balancers --names "$1" --query "LoadBalancers[0].LoadBalancerArn" --output text 2>/dev/null || true)
  if [ -z "$arn" ] || [ "$arn" = "None" ]; then
    arn=$(run elbv2 create-load-balancer --name "$1" --type application --scheme "$2" --subnets $SUB_A $SUB_C \
          --security-groups "$3" --tags Key=Project,Value=$PROJECT --query "LoadBalancers[0].LoadBalancerArn" --output text)
    log "   ALB $1 ($2) 만듦"
  else
    log "   ALB $1 있음"
  fi
  echo "$arn"
}
TG_FG=$(ensure_tg tg-fg 80 /apply.html)
TG_WAS=$(ensure_tg tg-was 8080 /actuator/health)
ALB_EXT=$(ensure_alb jeonse-alb-ext internet-facing $SG_ALB_EXT)
ALB_INT=$(ensure_alb jeonse-alb-int internal $SG_ALB_INT)

if [ "${DRY_RUN:-0}" != 1 ]; then
  log "   EC2가 running이 될 때까지 기다림"
  aws ec2 wait instance-running --instance-ids $I_FG1 $I_FG2 $I_SSO $I_WAS1 $I_WAS2 $I_WAS3 $I_GW $I_MOCK
fi
run elbv2 register-targets --target-group-arn "$TG_FG" --targets Id=$I_FG1 Id=$I_FG2 >/dev/null
run elbv2 register-targets --target-group-arn "$TG_WAS" --targets Id=$I_WAS1 Id=$I_WAS2 Id=$I_WAS3 >/dev/null

if [ "$(aws_ elbv2 describe-listeners --load-balancer-arn "$ALB_EXT" --query "length(Listeners)" --output text 2>/dev/null || echo 0)" = "0" ]; then
  run elbv2 create-listener --load-balancer-arn "$ALB_EXT" --protocol HTTP --port 80 \
      --default-actions Type=forward,TargetGroupArn=$TG_FG >/dev/null
  log "   External L4 리스너 HTTP 80 → tg-fg"
fi
if [ "$(aws_ elbv2 describe-listeners --load-balancer-arn "$ALB_INT" --query "length(Listeners)" --output text 2>/dev/null || echo 0)" = "0" ]; then
  L_INT=$(run elbv2 create-listener --load-balancer-arn "$ALB_INT" --protocol HTTP --port 80 \
      --default-actions "Type=fixed-response,FixedResponseConfig={StatusCode=404,ContentType=text/plain,MessageBody=no}" \
      --query "Listeners[0].ListenerArn" --output text)
  run elbv2 create-rule --listener-arn "$L_INT" --priority 10 \
      --conditions Field=path-pattern,Values='/internal/*' --actions Type=forward,TargetGroupArn=$TG_WAS >/dev/null
  log "   Internal L4 리스너 HTTP 80, 규칙 /internal/* → tg-was"
fi

[ "${DRY_RUN:-0}" = 1 ] && { log "== DRY_RUN 끝 (아무것도 만들지 않았음)"; exit 0; }

log "== 6) 주소·IP를 infra/outputs.env에 저장"
ip_of() { aws_ ec2 describe-instances --instance-ids "$1" --query "Reservations[0].Instances[0].$2" --output text; }
for n in FG1 FG2 SSO WAS1 WAS2 WAS3 GW MOCK; do
  v="I_$n"; put "ID_$n" "${!v}"
  put "PUB_$n" "$(ip_of ${!v} PublicIpAddress)"
  put "PRIV_$n" "$(ip_of ${!v} PrivateIpAddress)"
done
put TG_FG "$TG_FG"; put TG_WAS "$TG_WAS"
put ALB_EXT_DNS "$(aws_ elbv2 describe-load-balancers --load-balancer-arns "$ALB_EXT" --query "LoadBalancers[0].DNSName" --output text)"
put ALB_INT_DNS "$(aws_ elbv2 describe-load-balancers --load-balancer-arns "$ALB_INT" --query "LoadBalancers[0].DNSName" --output text)"
load_outputs; put MOCK_HOST "$PUB_MOCK"

log "== 7) RDS가 available이 될 때까지 기다림 (Multi-AZ는 15~20분. 이 창은 그대로 두세요)"
aws rds wait db-instance-available --db-instance-identifier jeonse-db || aws rds wait db-instance-available --db-instance-identifier jeonse-db
put RDS_ENDPOINT "$(aws_ rds describe-db-instances --db-instance-identifier jeonse-db --query "DBInstances[0].Endpoint.Address" --output text)"
put RDS_VERSION "$(aws_ rds describe-db-instances --db-instance-identifier jeonse-db --query "DBInstances[0].EngineVersion" --output text)"
put RDS_MULTIAZ "$(aws_ rds describe-db-instances --db-instance-identifier jeonse-db --query "DBInstances[0].MultiAZ" --output text)"

log "== 끝. infra/outputs.env:"
cat "$OUT"
echo
echo "External L4 주소: http://$(grep ^ALB_EXT_DNS= "$OUT" | cut -d= -f2)"
echo "다음: bash infra/deploy.sh"
