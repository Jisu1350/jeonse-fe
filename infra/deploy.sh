#!/usr/bin/env bash
# =============================================================================
# infra/deploy.sh — 만든 AWS에 배포 (지시서 12-4)
#   bash infra/deploy.sh          전체 배포 (빌드 → 설정 → DB → 서버 7대 → 헬스 확인)
#   bash infra/deploy.sh test     Mock 서버(Test Node)에 test/ 와 infra/fault.sh 만 다시 올림
#
# | 서버            | 올리는 것                                   | 서비스(systemd)  |
# |-----------------|---------------------------------------------|------------------|
# | WAS 1·2·3       | was.jar, config/validators.yaml·policy.yaml | jeonse-was       |
# | External Gateway| gateway.jar                                 | jeonse-gateway   |
# | Mock(Test Node) | mock.jar, test/, fault.sh, 키, mysql·python3 | jeonse-mock      |
# | Front Gateway 1·2| nginx.conf(WAS 3대 IP), web/*.html         | nginx            |
# | SSO             | (Keycloak 미배포: 지시서 11-4 임시 = X-Demo-User 헤더) | -        |
# 빌드는 WAS1(t3.medium)에서 하고 jar는 S3 버킷을 거쳐 각 서버로 보냄 (PC에 Java 불필요)
# 비밀값은 각 서버 /etc/jeonse.env (권한 600). 로그는 /var/log/jeonse/<서버>.log
# =============================================================================
. "$(dirname "$0")/common.sh"
load_outputs
[ -f "$ROOT/infra/secrets.env" ] && . "$ROOT/infra/secrets.env"
: "${RDS_ENDPOINT:?outputs.env에 RDS_ENDPOINT가 없음 → create.sh가 끝났는지 확인}"
: "${DB_PASSWORD:?DB_PASSWORD 없음 (infra/secrets.env)}"
MODE=${1:-all}
cd "$ROOT"

wait_ready() {   # cloud-init(자바·nginx 설치)이 끝날 때까지
  for i in $(seq 1 60); do
    rsh "$1" "cloud-init status 2>/dev/null | grep -q done" && return 0
    sleep 5
  done
  log "   !! $1 준비 안 됨 (계속 진행)"
}

push_test() {
  log "== Mock(Test Node)에 test/, fault.sh, 키, 접속 정보 올리기"
  tar --exclude='test/results/*.csv' -czf "$TMP/test.tar.gz" test infra/fault.sh infra/local/gateway_check.sh 2>/dev/null || tar -czf "$TMP/test.tar.gz" test infra/fault.sh
  cat > "$TMP/mock_outputs.env" <<E
ON_MOCK=1
RDS_ENDPOINT=$RDS_ENDPOINT
DB_USER=jeonse
DB_PASSWORD=$DB_PASSWORD
ALB_INT_DNS=$ALB_INT_DNS
ALB_EXT_DNS=$ALB_EXT_DNS
PRIV_WAS1=$PRIV_WAS1
PRIV_WAS2=$PRIV_WAS2
PRIV_WAS3=$PRIV_WAS3
PRIV_GW=$PRIV_GW
PRIV_MOCK=$PRIV_MOCK
MOCK=http://localhost:8080
GW=http://$PRIV_GW:8080
E
  rcp "$TMP/test.tar.gz" "$TMP/mock_outputs.env" "$KEY_FILE" ec2-user@"$PUB_MOCK":/home/ec2-user/
  rsh "$PUB_MOCK" 'set -e; mkdir -p ~/jeonse ~/results ~/.ssh; tar -xzf ~/test.tar.gz -C ~/jeonse;
    mv ~/mock_outputs.env ~/outputs.env; chmod 600 ~/outputs.env;
    mv ~/'"$(basename "$KEY_FILE")"' ~/.ssh/jeonse-key.pem; chmod 600 ~/.ssh/jeonse-key.pem;
    find ~/jeonse -name "*.sh" -exec sed -i "s/\r$//" {} +; echo "   Mock: ~/jeonse/test 준비됨"'
}

if [ "$MODE" = test ]; then push_test; exit 0; fi

log "== 0) 서버 준비(자바·nginx 설치) 기다리기"
for h in $PUB_WAS1 $PUB_WAS2 $PUB_WAS3 $PUB_GW $PUB_MOCK $PUB_FG1 $PUB_FG2; do wait_ready "$h" & done; wait
log "   준비 끝"

log "== 1) 소스를 S3로 → WAS1에서 빌드 → jar를 S3로 (3~6분)"
tar --exclude=./.git --exclude='./*/build' --exclude=./.gradle --exclude=./infra/.tmp \
    --exclude='*.env' --exclude='*.pem' --exclude=./docs -czf "$TMP/src.tar.gz" .
aws s3 cp "$(wp "$TMP/src.tar.gz")" "s3://$BUCKET/src.tar.gz" --only-show-errors
rsh "$PUB_WAS1" "set -e; rm -rf ~/src && mkdir ~/src && cd ~/src
  aws s3 cp s3://$BUCKET/src.tar.gz . --only-show-errors && tar -xzf src.tar.gz
  sed -i 's/\r$//' gradlew && chmod +x gradlew
  ./gradlew :was:bootJar :gateway:bootJar :mock:bootJar -x test --no-daemon -q
  for m in was gateway mock; do aws s3 cp \$m/build/libs/\$m.jar s3://$BUCKET/jars/\$m.jar --only-show-errors; done
  ls -la */build/libs/*.jar"

log "== 2) 설정(validators.yaml, policy.yaml): 주소 바꾸고 S3에도 올림"
GATEWAY_READY=0
grep -q 'TODO: 세트 2' gateway/src/main/java/com/jeonsefe/gateway/externalgateway/CircuitBreaker.java || GATEWAY_READY=1
sed -e "s#http://mock:8080#http://$PRIV_MOCK:8080#g" -e "s#http://MOCK:8080#http://$PRIV_MOCK:8080#g" \
    -e "s#EXTERNAL_GATEWAY#$PRIV_GW#g" -e "s#http://gateway:8080#http://$PRIV_GW:8080#g" config/validators.yaml > "$TMP/validators.yaml"
if [ $GATEWAY_READY = 1 ]; then
  sed -i "s#url: \"http://$PRIV_MOCK:8080/registry/check\"#url: \"http://$PRIV_GW:8080/gateway/registry\"#" "$TMP/validators.yaml"
  log "   registry → External Gateway ($PRIV_GW)"
else
  log "   !! gateway 미구현 → registry는 Mock 등기부로 바로 (임시)"
fi
cp config/policy.yaml "$TMP/policy.yaml"
aws s3 cp "$(wp "$TMP/validators.yaml")" "s3://$BUCKET/validators.yaml" --only-show-errors
aws s3 cp "$(wp "$TMP/policy.yaml")" "s3://$BUCKET/policy.yaml" --only-show-errors
grep -E "registry|url" "$TMP/validators.yaml" | head -5

log "== 3) Mock 서버: mock.jar 시작 + DB 스키마 적용"
DB_URL="jdbc:mysql://$RDS_ENDPOINT:3306/jeonse?sslMode=REQUIRED&allowPublicKeyRetrieval=true&serverTimezone=UTC"
install_service() {   # install_service 호스트 서비스명 jar 서버이름 [추가환경...]
  local host=$1 svc=$2 jar=$3 name=$4; shift 4
  local envs="HOSTNAME=$name
DB_URL=$DB_URL
DB_USER=jeonse
DB_PASSWORD=$DB_PASSWORD
INTERNAL_LB_URL=http://$ALB_INT_DNS"
  for e in "$@"; do envs="$envs
$e"; done
  rsh "$host" "set -e
    sudo mkdir -p /opt/jeonse /var/log/jeonse /opt/jeonse/config && sudo chown -R ec2-user /opt/jeonse /var/log/jeonse
    aws s3 cp s3://$BUCKET/jars/$jar.jar /opt/jeonse/app.jar --only-show-errors
    printf '%s\n' \"$envs\" | sudo tee /etc/jeonse.env >/dev/null && sudo chmod 600 /etc/jeonse.env
    sudo tee /etc/systemd/system/$svc.service >/dev/null <<U
[Unit]
Description=$svc
After=network-online.target
[Service]
User=ec2-user
EnvironmentFile=/etc/jeonse.env
WorkingDirectory=/opt/jeonse
ExecStart=/usr/bin/java -jar /opt/jeonse/app.jar
StandardOutput=append:/var/log/jeonse/$name.log
StandardError=append:/var/log/jeonse/$name.log
Restart=no
[Install]
WantedBy=multi-user.target
U
    sudo systemctl daemon-reload && sudo systemctl enable $svc >/dev/null 2>&1 && sudo systemctl restart $svc
    echo '   '$name' 시작'"
}
install_service "$PUB_MOCK" jeonse-mock mock mock
rcp db/schema.sql db/seed.sql ec2-user@"$PUB_MOCK":/home/ec2-user/
rsh "$PUB_MOCK" "export MYSQL_PWD='$DB_PASSWORD'; M='mysql -h $RDS_ENDPOINT -u jeonse jeonse'
  if [ \"\$(\$M -N -e \"SHOW TABLES LIKE 'listing'\")\" = listing ]; then echo '   DB 테이블 이미 있음 (건너뜀)';
  else \$M < ~/schema.sql && \$M < ~/seed.sql && echo '   DB 스키마·매물 적용'; fi
  \$M -N -e 'SELECT COUNT(*) FROM listing' | sed 's/^/   매물 수: /'"

log "== 4) WAS 3대, External Gateway"
for n in 1 2 3; do
  h="PUB_WAS$n"
  rcp "$TMP/validators.yaml" "$TMP/policy.yaml" ec2-user@"${!h}":/home/ec2-user/
  rsh "${!h}" "sudo mkdir -p /opt/jeonse/config && sudo chown -R ec2-user /opt/jeonse && mv ~/validators.yaml ~/policy.yaml /opt/jeonse/config/"
  install_service "${!h}" jeonse-was was "was$n" SPRING_PROFILES_ACTIVE=demo CONFIG_SOURCE=file CONFIG_PATH=/opt/jeonse/config CONFIG_BUCKET=$BUCKET &
done
install_service "$PUB_GW" jeonse-gateway gateway gw "REGISTRY_URL=http://$PRIV_MOCK:8080/registry/check" &
wait

log "== 5) Front Gateway 2대: nginx (WAS 3대 IP), 화면"
cat > "$TMP/nginx.conf" <<N
# 배포용 Front Gateway (지시서 8장). 로그인(Keycloak) 미배포 → X-Demo-User 헤더 (지시서 11-4 임시)
events {}
http {
  include /etc/nginx/mime.types;
  upstream wasservers {
    server $PRIV_WAS1:8080 max_fails=1 fail_timeout=5s;
    server $PRIV_WAS2:8080 max_fails=1 fail_timeout=5s;
    server $PRIV_WAS3:8080 max_fails=1 fail_timeout=5s;
  }
  log_format front '\$time_iso8601 \$request \$status upstream=\$upstream_addr';
  access_log /var/log/nginx/access.log front;
  server {
    listen 80;
    location = / { return 302 /apply.html; }
    location ~ \.html\$ { root /usr/share/nginx/html; }
    location /api/ {
      proxy_set_header X-Demo-User \$http_x_demo_user;
      proxy_set_header Authorization \$http_authorization;
      proxy_connect_timeout 1s;
      proxy_pass http://wasservers;
    }
  }
}
N
for h in $PUB_FG1 $PUB_FG2; do
  rcp "$TMP/nginx.conf" web/*.html ec2-user@"$h":/home/ec2-user/ 2>/dev/null || rcp "$TMP/nginx.conf" ec2-user@"$h":/home/ec2-user/
  rsh "$h" 'sudo cp ~/nginx.conf /etc/nginx/nginx.conf; ls ~/*.html >/dev/null 2>&1 && sudo cp ~/*.html /usr/share/nginx/html/;
    sudo nginx -t -q && sudo systemctl restart nginx && echo "   nginx 시작"'
done

push_test

log "== 6) 헬스 확인 (WAS는 켜지는 데 30~60초)"
check() {  # check 이름 호스트
  for i in $(seq 1 40); do
    out=$(rsh "$2" "curl -s -m 2 localhost:8080/actuator/health || true")
    case "$out" in *UP*) echo "   $1: UP"; return 0;; esac
    sleep 3
  done
  echo "   $1: !! 응답 없음 → rsh로 /var/log/jeonse/$1.log 확인"
}
check was1 $PUB_WAS1 & check was2 $PUB_WAS2 & check was3 $PUB_WAS3 & check gw $PUB_GW & wait
rsh "$PUB_MOCK" "curl -s -o /dev/null -w '   mock: HTTP %{http_code}\n' -X GET localhost:8080/admin/status"
sleep 10
aws_ elbv2 describe-target-health --target-group-arn "$TG_WAS" --query "TargetHealthDescriptions[].[Target.Id,TargetHealth.State]" --output text | sed 's/^/   tg-was /'
aws_ elbv2 describe-target-health --target-group-arn "$TG_FG"  --query "TargetHealthDescriptions[].[Target.Id,TargetHealth.State]" --output text | sed 's/^/   tg-fg  /'

log "== 7) 실제 버전 (배치도 노트용)"
{
  echo "nginx: $(rsh $PUB_FG1 'nginx -v 2>&1')"
  echo "java: $(rsh $PUB_WAS1 'java -version 2>&1 | head -1')"
  echo "spring-boot: $(grep -o "springframework.boot' version '[0-9.]*" build.gradle | grep -o '[0-9.]*$')"
  echo "rds: MySQL $RDS_VERSION, MultiAZ=$RDS_MULTIAZ"
  echo "os: $(rsh $PUB_WAS1 'grep PRETTY_NAME /etc/os-release | cut -d= -f2')"
} | tee "$ROOT/infra/versions.txt"

echo
echo "끝. 브라우저: http://$ALB_EXT_DNS"
