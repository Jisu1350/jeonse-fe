# jeonse-fe
전세 가계약 신청·안전검증 시스템 (분산시스템아키텍처특론)

- 설계 문서·그림: [`docs/README.md`](docs/README.md) (Runtime·Module·Allocation·Test View)
- 측정 결과: [`docs/results/README.md`](docs/results/README.md) (최종 결과는 `docs/results/aws_1202_0107/`)
- 시험 방법·판정: [`docs/TestCase.md`](docs/TestCase.md), AWS 구축 기록: [`docs/AWS_구축기록.md`](docs/AWS_구축기록.md)

## 1. 내 PC에서 실행 (docker compose)

필요한 것: Docker Desktop, Git Bash(Windows) 또는 터미널(Mac/Linux)

```bash
cp .env.example .env              # 처음 한 번 (Windows cmd: copy .env.example .env)
docker compose up -d --build      # 처음엔 빌드로 몇 분 걸림
bash infra/local/smoke.sh         # 신청 → 검증 → 확정까지 한 번 확인
```

| 주소 | 무엇 |
|---|---|
| http://localhost/apply.html | 신청 화면 (매물 번호·사용자 번호 입력) |
| http://localhost/result.html | 결과 확인 화면 |
| http://localhost:8081/admin/status | Mock(가짜 외부 업체) 상태. 지연·탈락 비율·등기부 장애는 `/admin/*`로 바꿈 |
| http://localhost:8082 | External Gateway (세트 2 등기부 차단기) |

구성: front(nginx) → WAS 3대(was1~3) ← internal-lb(nginx, 판정 전달) / MySQL 8.4 / gateway → Mock 등기부.
끄기: `docker compose down` (DB까지 지우려면 `docker compose down -v`)

## 2. 품질 시험 (로컬)

```bash
bash test/qas1_run.sh 1                    # QAS1: WAS 1대 kill, 1회
FAULT=pause bash test/qas1_run.sh 1        # QAS1: WAS 1대 pause(응답 없음)
bash test/qas2_run.sh 1                    # QAS2: 등기부 장애 후 복구
python test/analyze.py test/results/qas1_<…>.csv        # 표·그래프 만들기
python3 test/analyze_qas2.py test/results/qas2_<…>.csv
```

결과는 `test/results/`에 생깁니다. 로컬 QAS2는 PC 메모리가 부족하면 결과를 믿기 어렵습니다 (`docs/results/qas2_local/README.md`).

## 3. AWS에서 실행 (배치도 그대로)

필요한 것: AWS CLI v2 (`aws configure`, 리전 ap-northeast-2), 키 페어 `jeonse-key` → `~/.ssh/jeonse-key.pem`, 예산 알림.
**비용이 나오니 시험하는 날만 켜고 그날 삭제합니다** (12/1: 약 6시간 30분, 예상 약 5,500원).

```bash
DRY_RUN=1 bash infra/create.sh    # 만들 것 미리보기 (아무것도 만들지 않음)
bash infra/create.sh              # EC2 8대, ALB 2개, RDS Multi-AZ, S3, IAM → infra/outputs.env
bash infra/deploy.sh              # WAS1에서 빌드 → 서버 7대 배포 → DB 스키마 → 헬스 확인
                                  # 화면: outputs.env의 ALB 주소/apply.html

bash infra/aws_run.sh "qas1:kill:20" "qas2:10"   # Mock 서버(Test Node) 안에서 nohup으로 측정
bash infra/aws_status.sh                         # 진행 보기
bash infra/aws_finish.sh                         # 결과 가져오기 → docs/results/aws_<날짜시각>/

bash infra/destroy.sh             # 전부 삭제, 남은 개수 출력 (모두 0인지 확인)
```

장애 직접 넣기: `bash infra/fault.sh <1|2|3> kill|pause|resume|start` (WAS 번호).
Git Bash에서 실행합니다 (`MSYS_NO_PATHCONV=1`, 경로 변환은 `infra/common.sh`가 처리).

## 4. Git에 올리지 않는 것
`.env`, `*.pem`, `infra/outputs.env`, `infra/secrets.env`(DB 비밀번호), `infra/.tmp/`
