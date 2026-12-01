# AWS 구축 기록 (12/1, 아영)

## 1. 한 일과 시각 (한국 시간)
| 시각 | 한 일 | 결과 |
|---|---|---|
| 18:20 | AWS 콘솔 로그인 (루트, 패스키 기기 없음 → 이메일·전화 대체 인증) | 성공 |
| 18:30 | IAM 사용자 `jeonse-cli`(CLI 전용) + 액세스 키, `aws configure` (서울) | 성공 |
| 18:35 | 예산 $35(약 5만 원), 알림 40%·80%·100% | 성공 |
| 18:38 | 키 페어 `jeonse-key` | 성공 |
| 18:38 | `DRY_RUN=1 create.sh` → 배치도와 비교 | **VPC·서브넷이 None** → 기본 VPC가 없었음 → `aws ec2 create-default-vpc` |
| 18:41 | `create.sh` (1차) | **보안 그룹 이름 `sg-…` 거부** (AWS 규칙: 이름이 sg-로 시작 불가) → 이름은 `jeonse-…`, Name 태그는 `sg-…` |
| 18:45 | `create.sh` (2차) | RDS 생성 시작 후 Git Bash 창 멈춤 → 스크립트도 멈춤 |
| 18:53 | `create.sh` (3차, 이미 있는 것은 건너뜀) | EC2 8대·ALB 2개·대상 그룹 2개 생성, 18:56 RDS Multi-AZ available |
| 18:59 | `deploy.sh` (1차) | Windows용 aws.exe가 `/c/dev/…` 경로를 못 읽음 → `cygpath -w`로 변환 |
| 19:00 | `deploy.sh` (2차) | WAS1에서 빌드(1분) → 서버 7대 배포 → 헬스 UP, 대상 그룹 healthy 5개 |
| 19:05 | 브라우저 smoke, 시연 녹화 | 매물 1 확정 / 시연: 1~10번 탈락 → 11번 확정, was1 kill 뒤에도 확정 |
| 19:20 | QAS1 kill 1회 시험 (AWS) | 판정 68건, 최대 지연 0.192초, 재전송 33, 전송 실패 0 → 합격 |
| 19:22 | QAS1 kill 20회 (Mock 서버 안 nohup) | **15/20 기준 미달** — 재전송 2번이 10ms 안에 모두 죽은 WAS로(즉시 502) → TestCase 참고 |
| 19:45 | (지수 로컬 QAS2) 차단기가 닫히자마자 다시 열림 발견 | gateway 차단기 "최근 20개"를 **보낸 순서** 기준으로 수정 |
| 20:25 | 재전송 수정 (0.5초 간격, 15초까지) | 지수와 결정 (12번 3-2 선택지 B) |
| 20:29 | `deploy.sh` (gateway + 두 수정) | 전부 UP·healthy, gateway 경유 등기부 PASS 확인 |
| 20:31 | 연속 측정 시작: pause 20 → QAS2 10 → kill 20 | 01:00쯤 끝 → **삭제 01:30** (늦어도 03:00) |

**AWS 켠 시각: 18:42 (RDS 생성 시작)** → 삭제 시각: ____ → Billing 금액: ____ 원

## 2. 실제 버전 (배치도 노트용)
nginx 1.30.7 / Java 17.0.21.1 (Amazon Corretto) / Spring Boot 3.2.12 / MySQL 8.4.13 Multi-AZ (db.t3.medium) / Amazon Linux 2023.12

## 3. 배치도·지시서와 다르게 한 것
| 무엇 | 지시서 | 실제 | 이유 |
|---|---|---|---|
| 보안 그룹 이름 | sg-alb-ext 등 | 그룹 이름 `jeonse-alb-ext`, Name 태그 `sg-alb-ext` | AWS가 sg-로 시작하는 이름을 거부 |
| IAM 역할 | WAS만, S3 Get만 | EC2 전부, S3 Get+Put | 빌드한 jar를 S3를 거쳐 각 서버로 보내려고 |
| 빌드 위치 | 내 PC `./gradlew` | WAS1(t3.medium)에서 빌드 | 아영 PC에 Java 17·Docker 없음 |
| 설정 읽기 | WAS가 S3에서 | 각 WAS의 `/opt/jeonse/config` 파일 (S3에도 올려 둠) | WAS 코드가 아직 file만 지원 (인수인계) |
| SSO 서버 | Keycloak 22 | EC2만 켜 두고 미배포, 화면은 X-Demo-User | 지시서 11-4 임시 방법 |
| 화면 | apply.html, result.html | 시연용 간단한 화면 새로 만듦 | main에 화면이 없었음 |
| RDS 백업 | (없음) | 백업 보존 0일 | 측정용·당일 삭제, 비용 |
| SSH | 팀 IP | 아영 PC IP + Mock→WAS(장애 주입) | Test Node에서 fault.sh 실행 |

## 4. "만들어 보니" 후보
- **AI가 만든 스크립트도 실제 계정에서 돌려 봐야 안다**: 보안 그룹 이름 규칙(sg-), 기본 VPC가 없는 계정, Windows Git Bash 경로 변환 — 세 가지 모두 DRY_RUN·첫 실행에서 발견해 고침
- **DRY_RUN(미리보기)으로 배치도와 한 줄씩 비교** → None을 발견해 요금이 나오기 전에 고침
- **"이미 있으면 건너뛰기"로 만든 스크립트** 덕분에 중간에 멈춰도 다시 실행만 하면 됨 (3번 실행)
- **측정을 Test Node(Mock 서버) 안에서 nohup으로** → 내 PC·와이파이와 무관하게 측정 (와이파이 끊기는 시간 대비)
- **kill 결과가 로컬(1.1초)보다 AWS(0.19초)가 빠름** → 원인 분석 필요 (20회 결과 보고 정리)
