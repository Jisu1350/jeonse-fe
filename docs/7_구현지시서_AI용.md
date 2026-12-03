# JEONSE:FE 구현 지시서 (AI 코딩 도구에게 주는 문서)

> 이 문서는 AI 코딩 도구(Claude Code, Cursor 등)에게 그대로 줍니다.
> 함께 줄 것: `docs/` 안의 EA 그림 PNG 20장, `JEONSE_FE_최종_QAS_상수.md`
> **12/2 개정**: 12/1 AWS 시험으로 바뀐 것을 반영 (5-2 판정 전달, 5-5 차단기 record·결과 전달, 6-1 설정값, 2장 실제 버전). 바뀐 곳은 **[12/1]** 표시.
> 기준: EA 모델(Runtime View, Module View, Allocation View). **이 문서와 그림이 다르면 그림이 맞습니다.** 다른 곳을 발견하면 구현하지 말고 먼저 알려 주세요.

---

## 0. 너(AI)에게: 역할과 규칙

너는 이미 끝난 아키텍처 설계를 **그대로 코드로 옮기는** 역할이다. 설계를 바꾸는 역할이 아니다.

1. **이름은 3장 표와 글자 하나까지 같게** 쓴다. 클래스, 메서드, 파라미터, 리턴 타입, 패키지 모두.
2. **3장 표에 없는 우리 클래스를 만들지 않는다.** 필요하다고 판단되면 만들기 전에 멈추고 "무엇이, 왜 필요한지"를 보고한다. 예외는 0-3에 있는 것뿐이다.
3. **public 메서드를 추가하거나 시그니처를 바꾸지 않는다.** private 메서드는 자유롭게 만들어도 된다.
4. **숫자(시간, 횟수, 한도)는 6장 설정값으로만** 쓴다. 코드에 숫자를 직접 쓰지 않는다.
5. 요청은 **한 번에 한 단계(15장 순서)**씩 처리하고, 끝나면 무엇을 만들었는지 파일 목록과 함께 요약한다.
6. 그림에 그려진 선(의존 관계)에 없는 호출을 만들지 않는다. 클래스 A가 B를 부르려면 그림에 A → B 선이 있어야 한다.

### 0-1. 모르는 것이 생기면
추측해서 만들지 말고 질문한다. 특히 다음은 반드시 묻는다.
- 그림에 없는 클래스, public 메서드, 테이블, 컬럼이 필요할 때
- 이 문서의 두 곳이 서로 다를 때
- 6장의 숫자를 바꿔야 할 것 같을 때

### 0-2. 하지 말 것
- JPA/Hibernate 쓰지 않기 (조건부 갱신 SQL이 그대로 보여야 함 → Spring JDBC `JdbcTemplate` 사용)
- 메시지 큐(Kafka 등), Redis, 별도 캐시 서버 추가하지 않기 (배치도에 없음)
- 비밀번호, 액세스 키를 코드나 Git에 넣지 않기 (환경 변수 사용)
- 테스트를 통과시키려고 6장의 숫자를 몰래 바꾸지 않기

### 0-3. 3장 표에 없어도 만들어도 되는 것
- Spring Boot 시작 클래스: `WasApplication`, `GatewayApplication`, `MockApplication` (`@Bean` 설정은 이 클래스 안에)
- 테스트 코드 클래스 (`src/test`)
- `mock/` 모듈 전체 (우리 시스템이 아니라 시험용 가짜 업체)
- 요청·응답 본문은 별도 DTO 클래스를 만들지 말고 `Map` 또는 3장의 Entity를 쓴다.

---

## 1. 무엇을 만드는가

**JEONSE:FE**: 전세 가계약 신청을 받아 접수번호를 주고, 외부 검증 4종(등기부, 임대인 체납, 보증보험 가심사, 본인확인)을 거쳐 **접수번호 순서대로** 한 명을 확정하는 시스템.

### 1-1. 기술 스택 (배치도와 같아야 함)

| 구분 | 사용 | 비고 |
|---|---|---|
| 언어 | Java 17 (Amazon Corretto 17) | |
| 서버 | Spring Boot 3.2.x (**[12/1] 실제 3.2.12, Java 17.0.21.1 Corretto**) | web, jdbc, actuator. 외부 호출은 WebClient(webflux) |
| DB | MySQL **8.4** (AWS RDS, 로컬은 Docker `mysql:8.4`) | 8.0은 RDS 지원 종료로 쓰지 않음 |
| 입구 | Nginx (AWS: Amazon Linux 2023 기본 패키지, **[12/1] 실제 1.30.7**) | 설치 후 `nginx -v` 버전을 팀에 알려 줄 것 |
| 로그인 | Keycloak **22.0.x** | 콘솔에서 수동 설정 (11장) |
| 설정 저장 | AWS S3 (로컬은 파일) | `validators.yaml`, `policy.yaml` |
| 빌드 | Gradle (Kotlin DSL 또는 Groovy 중 하나) | 멀티 모듈 |
| 시험 도구 | bash + `curl` + Python 3 (분석·그래프) | 13장 |

---

## 2. 저장소 구조

```
jeonse-fe/
├─ docs/                          ← 이 문서, EA 그림 PNG, 상수 문서
├─ settings.gradle               ← include common, was, gateway, mock
├─ common/                        ← WAS와 Gateway가 함께 쓰는 DB 접근 (Module View: WAS/DataAccessor, WAS/Entity)
│   └─ src/main/java/com/jeonsefe/was/dataaccessor/  ApplicationDao, ListingDao, ReceiptCounterDao, PendingRequestDao
│   └─ src/main/java/com/jeonsefe/was/entity/        Application, Listing, ReceiptCounter, PendingRequest, Verdict, ResultStatus, PendingStatus
├─ was/                           ← WAS 서버 1·2·3에 같은 jar (Module View: WAS/Controller, Apply, Verify, Confirm, Notify)
│   └─ src/main/java/com/jeonsefe/was/controller/    ApplyController, ResultController, InternalController
│   └─ src/main/java/com/jeonsefe/was/apply/         ApplyService
│   └─ src/main/java/com/jeonsefe/was/verify/        PipelineExecutor, HttpVerificationAdapter, ValidatorStep, VerificationStarter
│   └─ src/main/java/com/jeonsefe/was/confirm/       ConfirmService
│   └─ src/main/java/com/jeonsefe/was/notify/        NotificationService
├─ gateway/                       ← External Gateway 서버 (Module View: Gateway/ExternalGateway)
│   └─ src/main/java/com/jeonsefe/gateway/externalgateway/  CircuitBreaker, BreakerState, RegistryController
├─ frontgateway/nginx.conf        ← Module View: FrontEnd/FrontGateway
├─ web/apply.html, web/result.html ← Module View: FrontEnd/Web
├─ config/validators.yaml, config/policy.yaml ← Module View: Config (AWS에서는 S3에 올림)
├─ db/schema.sql, db/seed.sql
├─ mock/                          ← 시험용 가짜 업체 (Spring Boot, 시스템 밖)
├─ infra/create.sh, infra/destroy.sh, infra/deploy.sh, infra/outputs.env(자동 생성, Git 제외)
├─ test/                          ← 품질 테스트 스크립트와 결과
│   └─ qas1_run.sh, qas2_run.sh, analyze.py, results/
└─ docker-compose.yml             ← 내 PC 실행용
```

> **빌드 모듈은 4개**(common, was, gateway, mock)지만 **Java 패키지 이름은 Module View 그대로**다. `common` 모듈 안의 패키지도 `com.jeonsefe.was.dataaccessor`, `com.jeonsefe.was.entity`다. Gateway도 같은 DB의 `pending_request` 테이블을 쓰기 때문에 이렇게 나눴다.

---

## 3. 패키지와 클래스 (전부 24개, 이것만 만든다)

표기: `+` public, `-` private. 타입은 Java 그대로 (`Long`, `int`, `boolean`, `String`).

### 3-1. Controller (패키지 `com.jeonsefe.was.controller`, 모듈 was)

| 클래스 | Stereotype | 메서드 | HTTP |
|---|---|---|---|
| ApplyController | controller | `+ apply(listingId: Long, userId: Long): Application` | `POST /api/applications` |
| ResultController | controller | `+ getResult(applicationId: Long): ResultStatus` | `GET /api/applications/{id}/result` |
| InternalController | controller | `+ receiveVerdict(applicationId: Long, verdict: Verdict): void`<br>`+ receiveRegistryResult(applicationId: Long, verdict: Verdict): void` | `POST /internal/verdicts`<br>`POST /internal/registry-results` |

### 3-2. Apply (`com.jeonsefe.was.apply`)

| 클래스 | Stereotype | 메서드 |
|---|---|---|
| ApplyService | control | `+ issueReceiptNo(listingId: Long, userId: Long): Application` |

### 3-3. Verify (`com.jeonsefe.was.verify`)

| 클래스 | Stereotype | 속성 / 메서드 |
|---|---|---|
| PipelineExecutor | control | `+ run(applicationId: Long): void`<br>`+ onRegistryResult(applicationId: Long, verdict: Verdict): void`<br>`+ reload(): boolean`<br>`- check(steps: List<ValidatorStep>): boolean` |
| HttpVerificationAdapter | control | `+ call(step: ValidatorStep, applicationId: Long): Verdict` |
| ValidatorStep | entity | `- name: String`, `- url: String`, `- dependsOn: String`, `- passRule: String`, `- sinceVersion: int` |
| VerificationStarter | control | `+ onApplied(listingId: Long, receiptNo: int): void`<br>`+ onTurnPassed(listingId: Long, turn: int): void`<br>`+ cancelUnsent(listingId: Long): void` |

### 3-4. Confirm (`com.jeonsefe.was.confirm`)

| 클래스 | Stereotype | 메서드 |
|---|---|---|
| ConfirmService | control | `+ onVerdict(applicationId: Long, verdict: Verdict): void`<br>`+ continueFrom(listingId: Long): void` |

### 3-5. Notify (`com.jeonsefe.was.notify`)

| 클래스 | Stereotype | 메서드 |
|---|---|---|
| NotificationService | control | `+ send(applicationId: Long, message: String): void`<br>`+ findResult(applicationId: Long): ResultStatus` |

### 3-6. DataAccessor (`com.jeonsefe.was.dataaccessor`, 모듈 common)

| 클래스 | Stereotype | 메서드 |
|---|---|---|
| ApplicationDao | DAO | `+ insert(application: Application): void`<br>`+ findById(applicationId: Long): Application`<br>`+ findByTurn(listingId: Long, turn: int): Application`<br>`+ saveVerdict(applicationId: Long, verdict: Verdict): void`<br>`+ markStarted(applicationId: Long): int` |
| ListingDao | DAO | `+ confirmIfTurn(listingId: Long, turn: int, applicationId: Long): int`<br>`+ passTurn(listingId: Long, turn: int): int`<br>`+ findById(listingId: Long): Listing` |
| ReceiptCounterDao | DAO | `+ increment(listingId: Long): int` |
| PendingRequestDao | DAO | `+ enqueue(applicationId: Long, receiptNo: int): void`<br>`+ peekFirst(): PendingRequest`<br>`+ takeNext(): PendingRequest`<br>`+ putBack(requestId: Long): void`<br>`+ markDone(requestId: Long): void`<br>`+ countWaiting(): int` |

### 3-7. Entity (`com.jeonsefe.was.entity`, 모듈 common)

| 클래스 | Stereotype | 속성 / 값 |
|---|---|---|
| Application | entity | `applicationId: Long`, `listingId: Long`, `userId: Long`, `receiptNo: int`, `policyVersion: int`, `verdict: Verdict` |
| Listing | entity | `listingId: Long`, `currentTurn: int`, `confirmedApplicationId: Long`, `failStreak: int` |
| ReceiptCounter | entity | `listingId: Long`, `lastNo: int` |
| PendingRequest | entity | `requestId: Long`, `applicationId: Long`, `listingId: Long`, `receiptNo: int`, `status: PendingStatus` |
| Verdict | enumeration | `WAITING`, `IN_PROGRESS`, `PASS`, `FAIL` |
| ResultStatus | enumeration | `WAITING`, `CONFIRMED`, `FAILED` |
| PendingStatus | enumeration | `WAITING`, `SENDING`, `DONE` |

Entity 속성은 모두 private, getter/setter만 둔다 (로직 없음).

### 3-8. ExternalGateway (`com.jeonsefe.gateway.externalgateway`, 모듈 gateway)

| 클래스 | Stereotype | 메서드 / 값 | HTTP |
|---|---|---|---|
| RegistryController | controller | `+ check(applicationId: Long, receiptNo: int): Verdict` | `POST /gateway/registry` |
| CircuitBreaker | control | `+ request(applicationId: Long, receiptNo: int): Verdict`<br>`+ record(success: boolean): void`<br>`+ probe(): boolean`<br>`+ drain(): void` | |
| BreakerState | enumeration | `CLOSED`, `OPEN` | |

### 3-9. 호출 관계 (그림의 선, 이것 말고는 부르지 않는다)

| 부르는 쪽 → 불리는 쪽 | 그림의 선 글자 | 방식 |
|---|---|---|
| ApplyController → ApplyService | 신청 | 같은 프로세스 |
| ApplyService → ReceiptCounterDao | 번호 올리기 | 같은 트랜잭션 |
| ApplyService → ApplicationDao | 신청 저장 | 같은 트랜잭션 |
| ApplyService → policy.yaml | 현재 버전 확인 | S3/파일 읽기 (private 메서드, 10초 캐시) |
| ApplyService → VerificationStarter | 접수됨 (앞 K명이면 검증 시작) | **커밋 후** 호출 |
| VerificationStarter → ListingDao | 연속 탈락 수 읽기 | |
| VerificationStarter → ApplicationDao | 다음 K명 찾기, 시작 표시 | `findByTurn`, `markStarted` |
| VerificationStarter → PipelineExecutor | k+K번 검증 시작 | 스레드 풀에 제출 (비동기) |
| PipelineExecutor → validators.yaml | 반영 전 검사 후 다시 읽기 | S3/파일 |
| PipelineExecutor → HttpVerificationAdapter | 선행단계 순 호출 | |
| PipelineExecutor → ApplicationDao | 정책 버전 조회, 판정 먼저 저장 | `findById`, `saveVerdict` |
| PipelineExecutor → ConfirmService | 판정 전달 (3초 안에 응답 없으면 재전송) | **HTTP**: Internal L4 → `POST /internal/verdicts` → InternalController |
| HttpVerificationAdapter → ApplicationDao | 신청 정보 읽기 | `findById` (업체에 보낼 값) |
| HttpVerificationAdapter → 외부 검증 업체 3종 | 검증 호출 | HTTP (validators.yaml의 url) |
| HttpVerificationAdapter → CircuitBreaker | 등기부 검증 요청 (보내도 되는가) | **HTTP**: `POST /gateway/registry` → RegistryController |
| InternalController → ConfirmService | 판정 받기 | |
| InternalController → PipelineExecutor | 등기부 결과 받기 | |
| ConfirmService → ListingDao | 조건부 갱신 | `confirmIfTurn`, `passTurn`, `findById` |
| ConfirmService → ApplicationDao | 다음 차례 판정 조회 | `findById`, `findByTurn` |
| ConfirmService → VerificationStarter | 차례 넘어감, 확정 시 미전송 검증 취소 | |
| ConfirmService → NotificationService | 확정, 탈락 통보 | |
| ConfirmService → policy.yaml | 버전별 필수 검증 목록 확인 | S3/파일 (private 메서드) |
| ResultController → NotificationService | 결과 조회 | |
| NotificationService → ApplicationDao | 판정 읽기 | |
| NotificationService → ListingDao | 확정자 읽기 | |
| RegistryController → CircuitBreaker | 등기부 검증 요청 받기 | |
| CircuitBreaker → PendingRequestDao | 열림일 때 접수번호 순 보관, 닫힘 후 앞에서부터 꺼냄 | |
| CircuitBreaker → 등기부 업체 | 닫힘일 때 호출 초당 10회 / 열림일 때 시험 호출 | HTTP |
| CircuitBreaker → PipelineExecutor | 보류 건 등기부 결과 전달 | **HTTP**: Internal L4 → `POST /internal/registry-results` → InternalController |

---

## 4. DB (MySQL 8.4)

### 4-1. `db/schema.sql`

```sql
CREATE TABLE listing (
  listing_id                BIGINT PRIMARY KEY,
  current_turn              INT    NOT NULL DEFAULT 1,
  confirmed_application_id  BIGINT NULL,
  fail_streak               INT    NOT NULL DEFAULT 0
);

CREATE TABLE receipt_counter (
  listing_id  BIGINT PRIMARY KEY,
  last_no     INT    NOT NULL DEFAULT 0
);

CREATE TABLE application (
  application_id  BIGINT AUTO_INCREMENT PRIMARY KEY,
  listing_id      BIGINT NOT NULL,
  user_id         BIGINT NOT NULL,
  receipt_no      INT    NOT NULL,
  policy_version  INT    NOT NULL,
  verdict         ENUM('WAITING','IN_PROGRESS','PASS','FAIL') NOT NULL DEFAULT 'WAITING',
  UNIQUE KEY uk_listing_receipt (listing_id, receipt_no)
);

CREATE TABLE pending_request (
  request_id      BIGINT AUTO_INCREMENT PRIMARY KEY,
  application_id  BIGINT NOT NULL,
  listing_id      BIGINT NOT NULL,
  receipt_no      INT    NOT NULL,
  status          ENUM('WAITING','SENDING','DONE') NOT NULL DEFAULT 'WAITING',
  KEY idx_status_request (status, request_id)
);
```

### 4-2. `db/seed.sql`
- `listing`: listing_id 1~200, current_turn 1, fail_streak 0
- `receipt_counter`: listing_id 1~200, last_no 0

### 4-3. DAO가 써야 하는 SQL (그대로)

| 메서드 | SQL | 뜻 |
|---|---|---|
| `ReceiptCounterDao.increment` | `UPDATE receipt_counter SET last_no = LAST_INSERT_ID(last_no + 1) WHERE listing_id = ?` 다음 `SELECT LAST_INSERT_ID()` | 행 잠금이 커밋까지 유지 → 커밋 순서 = 접수 순서 (F2) |
| `ApplicationDao.markStarted` | `UPDATE application a JOIN listing l ON a.listing_id = l.listing_id SET a.verdict = 'IN_PROGRESS' WHERE a.application_id = ? AND a.verdict = 'WAITING' AND l.confirmed_application_id IS NULL` | 1행이면 내가 시작, 0행이면 이미 누가 시작했거나 확정됨 (중복 방지, F4) |
| `ApplicationDao.findByTurn` | `SELECT … FROM application WHERE listing_id = ? AND receipt_no = ?` | turn = 접수번호 |
| `ListingDao.confirmIfTurn` | `UPDATE listing SET confirmed_application_id = ?, fail_streak = 0 WHERE listing_id = ? AND current_turn = ? AND confirmed_application_id IS NULL` | **1행 확정, 0행 끝** (F1) |
| `ListingDao.passTurn` | `UPDATE listing SET current_turn = current_turn + 1, fail_streak = fail_streak + 1 WHERE listing_id = ? AND current_turn = ? AND confirmed_application_id IS NULL` | 차례 넘기기 + 연속 탈락 수 +1 |
| `PendingRequestDao.enqueue` | `INSERT INTO pending_request (application_id, listing_id, receipt_no) SELECT ?, listing_id, ? FROM application WHERE application_id = ?` | listing_id는 신청에서 채움 |
| `PendingRequestDao.takeNext` | 트랜잭션 안에서 `SELECT … WHERE status = 'WAITING' ORDER BY request_id LIMIT 1 FOR UPDATE SKIP LOCKED` → `UPDATE … SET status = 'SENDING'` | 같은 건을 두 번 보내지 않음 |
| `PendingRequestDao.putBack` | `UPDATE pending_request SET status = 'WAITING' WHERE request_id = ?` | request_id가 그대로라 **원래 자리** |
| `PendingRequestDao.peekFirst` | `SELECT … WHERE status = 'WAITING' ORDER BY request_id LIMIT 1` | 시험 호출용 |
| `PendingRequestDao.countWaiting` | `SELECT COUNT(*) FROM pending_request WHERE status IN ('WAITING','SENDING')` | F3 판단용 |

---

## 5. 기능별 동작

### 5-1. 접수 (F2, F5) — ApplyController, ApplyService

1. `POST /api/applications`, 본문 `{"listingId": 7}`. `userId`는 요청 헤더 `Authorization: Bearer <JWT>`의 payload에서 `user_id` 클레임을 읽는다 (서명 검증은 Nginx가 Keycloak에 맡겼으므로 WAS는 payload만 디코드).
2. `ApplyService.issueReceiptNo` (`@Transactional`):
   1. `receiptNo = receiptCounterDao.increment(listingId)`
   2. `policyVersion = policy.yaml의 currentVersion`
   3. `applicationDao.insert(new Application(listingId, userId, receiptNo, policyVersion, WAITING))`
   4. 커밋. 실패하면 전체 롤백(번호도 취소) → 컨트롤러는 `503`과 "다시 시도" 메시지
3. 커밋 **후** `verificationStarter.onApplied(listingId, receiptNo)` (`TransactionSynchronization.afterCommit` 사용)
4. 응답: `{"applicationId": 123, "receiptNo": 11}`

### 5-2. 검증 (세트 4, F5) — PipelineExecutor, HttpVerificationAdapter

**설정 읽기 (`reload`)**
- 시작할 때 한 번, 이후 `config.reload-interval-ms`마다 validators.yaml이 바뀌었는지 확인(S3 ETag 또는 파일 수정 시각)하고 바뀌었으면 `reload()`.
- `reload()`: 읽기 → `check(steps)` → 통과하면 새 목록으로 교체하고 `true`, 실패하면 **이전 목록 유지**하고 `false` (로그 `EVENT CONFIG_REJECTED`).
- `check(steps)`: 이름 중복 없음, `dependsOn`이 빈 문자열이거나 있는 단계 이름, 순환 없음, url 형식, passRule 형식(`필드 == 값`), sinceVersion ≥ 1.

**실행 (`run`)**
1. `app = applicationDao.findById(applicationId)`
2. 실행할 단계 = `sinceVersion ≤ app.policyVersion`인 단계, `dependsOn` 순서(위상 정렬). **registry(등기부)는 항상 첫 단계**다.
3. 단계마다 `verdict = adapter.call(step, applicationId)`
   - `FAIL` → 전체 FAIL, 남은 단계 중단
   - `WAITING` → 등기부가 보류됨. **여기서 멈추고 반환**. 결과는 나중에 `onRegistryResult`로 들어옴
   - `PASS` → 다음 단계
4. 모두 PASS면 PASS.
5. **판정 먼저 저장**: `applicationDao.saveVerdict(applicationId, verdict)` → 로그 `EVENT VERDICT_SAVED`
6. **판정 전달**: `POST {internal-lb}/internal/verdicts` `{"applicationId":…, "verdict":"PASS"}`
   - `verdict.timeout-ms`(3초) 안에 `200`이 아니면(타임아웃, 연결 거부, 5xx 모두) `verdict.retry-interval-ms`(0.5초) 뒤 재전송, 판정 저장 뒤 `verdict.retry-until-ms`(15초)까지 계속. 재전송할 때마다 로그 `EVENT VERDICT_RESENT`
   - **[12/1]** 원래는 "최대 2번"이었으나, 죽은 WAS에 ALB가 502를 즉시 돌려줘 2번이 10ms 안에 같은 서버로 소진됨(AWS kill 15/20). 서버는 Internal L4가 고르므로 검증 서버는 서버를 고르지 않는다
   - 15초까지 모두 실패하면 로그 `EVENT VERDICT_SEND_FAILED`만 남긴다 (판정은 이미 저장돼 있어 다음 판정의 `continueFrom`이 이어서 처리함)

**등기부 보류 결과 (`onRegistryResult`)**
- `app.verdict`가 `IN_PROGRESS`가 아니면 무시(로그만).
- `FAIL`이면 5·6번(저장, 전달)으로. `PASS`면 registry 다음 단계부터 3번을 이어서 실행.
- **[12/1]** `InternalController.receiveRegistryResult`는 **바로 200**을 주고, `onRegistryResult`는 별도 스레드에서 실행한다 (그 자리에서 다 돌면 gateway 전달이 타임아웃에 걸려 같은 신청이 두 번 돎).

**`HttpVerificationAdapter.call(step, applicationId)`**
- `app = applicationDao.findById(applicationId)` → `POST step.url` 본문 `{"applicationId", "listingId", "userId", "receiptNo"}`
- 타임아웃 `adapter.timeout-ms`(90초). 응답 JSON이 `passRule`(예: `result == OK`)을 만족하면 PASS, 아니면 FAIL.
- registry 단계의 url은 **External Gateway**(`/gateway/registry`)를 가리킨다. 응답이 `{"verdict":"WAITING"}`이면 WAITING을 돌려준다.
- 그 밖의 오류(타임아웃 등)는 FAIL이 아니라 **1번 재시도 후 FAIL** (외부 검증 업체 3종의 복구는 시나리오 밖).

### 5-3. 확정 (세트 1, F1, F4) — InternalController, ConfirmService

`InternalController.receiveVerdict` → `ConfirmService.onVerdict` → **모든 처리가 끝난 뒤에만 200 응답** (그래야 검증 서버의 재전송이 의미가 있음).

```
onVerdict(applicationId, verdict):
    process(applicationId)
    continueFrom(app.listingId)
    로그 EVENT CONFIRM_DONE app=… server=…

process(applicationId):          // private
    app = applicationDao.findById(applicationId)
    if app.verdict == PASS:
        if policy.yaml에 app.policyVersion 이 없으면: 로그 후 return
        rows = listingDao.confirmIfTurn(app.listingId, app.receiptNo, applicationId)
        if rows == 1:
            notificationService.send(applicationId, "CONFIRMED")
            verificationStarter.cancelUnsent(app.listingId)
            로그 EVENT CONFIRMED
    if app.verdict == FAIL:
        rows = listingDao.passTurn(app.listingId, app.receiptNo)
        if rows == 1:
            notificationService.send(applicationId, "FAILED")
            verificationStarter.onTurnPassed(app.listingId, app.receiptNo + 1)
            로그 EVENT TURN_PASSED

continueFrom(listingId):          // 규칙 3: 이어서 처리 (최대 confirm.continue-max 번)
    loop:
        listing = listingDao.findById(listingId)
        if listing.confirmedApplicationId != null: stop
        next = applicationDao.findByTurn(listingId, listing.currentTurn)
        if next == null or next.verdict in (WAITING, IN_PROGRESS): stop
        process(next.applicationId)
```

- **같은 판정이 두 번 와도 결과가 같아야 한다**(멱등). 조건부 갱신이 이것을 보장한다.
- 확정 서버는 상태를 메모리에 두지 않는다 (WAS 3대 어디서 처리해도 같음).

### 5-4. 검증 시작 (세트 3, F4) — VerificationStarter

**K 계산**: `K = min(window.base + listing.failStreak, window.max)` → 기본 2, 최대 8

```
onApplied(listingId, receiptNo):
    listing = listingDao.findById(listingId)
    if listing.confirmedApplicationId != null: return
    if receiptNo <= listing.currentTurn + K: start(applicationId of receiptNo)

onTurnPassed(listingId, turn):
    listing = listingDao.findById(listingId)
    for r in turn .. turn + K:
        app = applicationDao.findByTurn(listingId, r)
        if app != null: start(app.applicationId)

start(applicationId):             // private
    if applicationDao.markStarted(applicationId) == 1:   // 1행일 때만 (다른 WAS와 중복 방지)
        검증 스레드 풀에 pipelineExecutor.run(applicationId) 제출
        로그 EVENT VERIFY_STARTED

cancelUnsent(listingId):
    이 서버의 검증 스레드 풀 대기열에서 해당 매물의 아직 시작 안 한 작업을 뺀다.
    (다른 WAS에서는 markStarted가 확정 여부를 보므로 새 검증이 시작되지 않는다.
     이미 외부로 나간 호출은 끝까지 간다 — 확정 이후 호출이라 QAS6 집계 밖)
```

- 검증 스레드 풀 크기: `verify.threads` (검증 1건이 외부 대기로 수 분 걸리므로 크게).

### 5-5. 등기부 차단 (세트 2, F3) — gateway 모듈

**`RegistryController.check`** (`POST /gateway/registry`, 본문 `{"applicationId", "receiptNo"}`) → `circuitBreaker.request(…)` → 응답 `{"verdict": "PASS"|"FAIL"|"WAITING"}`

**`CircuitBreaker.request(applicationId, receiptNo)`**
```
if state == OPEN or pendingRequestDao.countWaiting() > 0:      // F3: 보류가 남아 있으면 새 요청도 뒤에 선다 (모든 매물)
    pendingRequestDao.enqueue(applicationId, receiptNo); return WAITING
토큰 1개 얻기 (초당 registry.rate-per-sec, 토큰 버킷)
등기부 업체 호출 (타임아웃 registry.timeout-ms)
record(성공 여부)
성공 → 결과(PASS/FAIL) 반환
실패 → enqueue 후 WAITING 반환
```

**`record(success)`**: 최근 `breaker.window-size`(20)개 결과를 기억. 그중 실패가 `breaker.failure-threshold`(10)개 이상이면 `OPEN` → 로그 `EVENT BREAKER_OPEN`.
- **[12/1] "최근 20개"는 보낸 순서로 센다.** 보낼 때 칸을 잡고(private `beginSend`) 결과가 오면 그 칸을 채운다(private `finishSend`). 응답 온 순서로 세면 정상(40~60초 뒤)보다 오류(즉시)가 먼저 쌓여, 닫힌 직후 다시 열린다.
- 알려진 한계: 업체가 응답 없이 멈추면(90초 타임아웃) 칸이 덮인 뒤에 실패가 도착해 열리지 않는다.

**`probe()`** (OPEN일 때 스케줄러가 부름): `peekFirst()`의 맨 앞 1건을 `takeNext()`로 가져와 등기부에 보낸다 (시험 호출도 실제 보류 건으로 한다).
- 성공 → `markDone`, 결과를 WAS에 전달, `CLOSED` → 로그 `EVENT BREAKER_CLOSED` → 반환 `true`
- 실패 → `putBack` → `false`
- 간격: 열린 지 `breaker.probe-slowdown-after-ms`(5분) 전에는 `breaker.probe-interval-ms`(5초), 그 뒤에는 `breaker.probe-interval-slow-ms`(15초)

**`drain()`** (CLOSED이고 보류가 있으면 계속 도는 루프):
```
while state == CLOSED:
    토큰 1개 얻기 (초당 10회)
    req = pendingRequestDao.takeNext(); 없으면 100ms 쉬고 다시
    등기부 업체로 **비동기** 전송 (WebClient, 응답 40~60초를 기다리는 동안 다음 건을 계속 보냄)
      성공 → markDone(req.requestId), record(true), 결과를 WAS에 전달
      오류 → putBack(req.requestId), record(false)      // 원래 자리
```
- **결과를 WAS에 전달**: `POST {internal-lb}/internal/registry-results` `{"applicationId", "verdict"}`. 실패하면 3번까지 재시도.
- gateway가 시작될 때 `SENDING`으로 남은 건은 `WAITING`으로 되돌린다. **[12/1] 미구현** (PendingRequestDao에 메서드 필요, 3장 표 밖 → 추가하려면 먼저 그림부터)
- 등기부로 가는 모든 호출(직접, drain, probe)은 **같은 토큰 버킷**을 쓴다.

### 5-6. 결과 조회 — ResultController, NotificationService

`GET /api/applications/{id}/result` → `notificationService.findResult(id)` → `{"status": "CONFIRMED"}`

```
findResult(applicationId):
    app = applicationDao.findById(applicationId); listing = listingDao.findById(app.listingId)
    if listing.confirmedApplicationId == applicationId: CONFIRMED
    else if app.verdict == FAIL or listing.confirmedApplicationId != null: FAILED
    else: WAITING
```

`send(applicationId, message)`: 로그 `EVENT NOTIFY app=… message=…`만 남긴다 (실제 문자·메일 발송은 범위 밖).

---

## 6. 설정값 (숫자는 여기에만)

### 6-1. `was/src/main/resources/application.yml`

```yaml
server.port: 8080
spring.datasource:
  url: ${DB_URL}            # jdbc:mysql://<rds-endpoint>:3306/jeonse
  username: ${DB_USER}
  password: ${DB_PASSWORD}
internal-lb: ${INTERNAL_LB_URL}           # http://<Internal L4 DNS>
config:
  source: ${CONFIG_SOURCE:file}           # file | s3
  bucket: ${CONFIG_BUCKET:}
  path: ${CONFIG_PATH:../config}
  reload-interval-ms: 10000
verdict:
  timeout-ms: 3000          # 세트 1: 3초 안에 응답 없으면 재전송
  retry-max: 2              # 재전송 최대 2번 (아래 retry-until-ms 안이면 더 함)
  retry-interval-ms: 500    # [12/1] 재전송 사이 0.5초
  retry-until-ms: 15000     # [12/1] 판정 저장 뒤 15초까지는 재전송
confirm:
  continue-max: 20          # 이어서 처리 반복 상한
window:
  base: 2                   # 세트 3: K = 2 + 연속 탈락 수
  max: 8                    #        최대 8
verify:
  threads: 300
adapter:
  timeout-ms: 90000         # 외부 검증 최대 60초 + 여유
management.endpoints.web.exposure.include: health
```

### 6-2. `gateway/src/main/resources/application.yml`

```yaml
server.port: 8080
spring.datasource: { url: ${DB_URL}, username: ${DB_USER}, password: ${DB_PASSWORD} }
internal-lb: ${INTERNAL_LB_URL}
registry:
  url: ${REGISTRY_URL}      # 등기부 업체(Mock) 주소
  rate-per-sec: 10          # 세트 2: 업체 한도 초당 10회 (토큰 버킷)
  timeout-ms: 90000
breaker:
  window-size: 20           # 최근 20회 중
  failure-threshold: 10     # 10회 실패면 열림
  probe-interval-ms: 5000   # 열린 동안 5초마다 시험 호출
  probe-slowdown-after-ms: 300000   # 5분 뒤에는
  probe-interval-slow-ms: 15000     # 15초마다
```

### 6-3. `config/validators.yaml` (처음: 버전 1, 4단계)

```yaml
steps:
  - { name: registry,    url: "http://EXTERNAL_GATEWAY:8080/gateway/registry", dependsOn: "",       passRule: "verdict == PASS", sinceVersion: 1 }
  - { name: landlordTax, url: "http://MOCK:8080/verify/landlord-tax",          dependsOn: registry, passRule: "result == OK",   sinceVersion: 1 }
  - { name: insurance,   url: "http://MOCK:8080/verify/insurance",             dependsOn: registry, passRule: "result == OK",   sinceVersion: 1 }
  - { name: identity,    url: "http://MOCK:8080/verify/identity",              dependsOn: registry, passRule: "result == OK",   sinceVersion: 1 }
```

QAS5 시연 때 **이 파일에 한 줄만 추가**한다 (코드 수정 없음):
```yaml
  - { name: buildingViolation, url: "http://MOCK:8080/verify/building-violation", dependsOn: registry, passRule: "result == OK", sinceVersion: 2 }
```

### 6-4. `config/policy.yaml`

```yaml
currentVersion: 1           # QAS5 시연 때 2로 올림
required:
  1: [registry, landlordTax, insurance, identity]
  2: [registry, landlordTax, insurance, identity, buildingViolation]
```

`EXTERNAL_GATEWAY`, `MOCK`은 배포할 때 실제 사설 IP로 바꾼다 (`infra/deploy.sh`).

---

## 7. 화면 (`web/`)

순수 HTML + JavaScript 1장씩 (프레임워크 없음). 로그인은 keycloak-js 22 버전을 CDN에서 불러 쓴다.

| 파일 | 내용 |
|---|---|
| `apply.html` | 로그인 → 매물 번호 선택(1~200) → **신청** 버튼 → `POST /api/applications` → "접수번호 N번" 표시 + 결과 화면 링크 |
| `result.html?id=…` | `GET /api/applications/{id}/result`를 5초마다 → 대기 중 / **확정** / 탈락 표시 |

요청마다 `Authorization: Bearer <keycloak token>` 헤더를 붙인다.

---

## 8. Front Gateway (`frontgateway/nginx.conf`)

```nginx
events {}
http {
  upstream wasservers {                        # WAS 서버 1·2·3 (배치도의 HTTP 8080 선 6개). 이름에 밑줄(_) 금지: Host 헤더로 넘어가 Tomcat이 400을 냄
    server WAS1_IP:8080 max_fails=1 fail_timeout=5s;
    server WAS2_IP:8080 max_fails=1 fail_timeout=5s;
    server WAS3_IP:8080 max_fails=1 fail_timeout=5s;
  }
  server {
    listen 80;
    location = / { return 302 /apply.html; }
    location ~ \.html$ { root /usr/share/nginx/html; }          # apply.html, result.html

    location /realms/    { proxy_pass http://SSO_IP:8080; include /etc/nginx/kc_headers.conf; }   # 로그인 화면
    location /resources/ { proxy_pass http://SSO_IP:8080; include /etc/nginx/kc_headers.conf; }

    location /api/ {
      auth_request /_auth;                                       # 로그인 확인 (SSO)
      proxy_set_header Authorization $http_authorization;
      proxy_pass http://wasservers;
    }
    location = /_auth {
      internal;
      proxy_pass http://SSO_IP:8080/realms/jeonse/protocol/openid-connect/userinfo;
      proxy_pass_request_body off;
      proxy_set_header Content-Length "";
      proxy_set_header Authorization $http_authorization;
      include /etc/nginx/kc_headers.conf;
    }
  }
}
```

`kc_headers.conf`: `proxy_set_header Host $host; proxy_set_header X-Forwarded-Host $host; proxy_set_header X-Forwarded-Proto $scheme; proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`
(브라우저가 받은 토큰의 발급자 주소와 `/_auth`가 묻는 주소가 같아야 Keycloak이 200을 준다. 그래서 Host 헤더를 그대로 넘긴다.)

`WAS1_IP` 등은 배포할 때 바꾼다.

---

## 9. Mock 서버 (`mock/`, 시험용 가짜 업체)

Spring Boot 1개. 포트 8080.

| 주소 | 동작 |
|---|---|
| `POST /registry/check` | 등기부. 지연 후 `{"verdict":"PASS"|"FAIL"}`. **초당 10회를 넘으면 429** |
| `POST /verify/landlord-tax`, `/verify/insurance`, `/verify/identity`, `/verify/building-violation` | 지연 후 `{"result":"OK"|"NG"}` |
| `POST /admin/registry/down` | 등기부 장애: 즉시 503 |
| `POST /admin/registry/up?errorRate=0.05` | 등기부 복구. 응답의 errorRate 비율은 500 |
| `POST /admin/latency?min=40000&max=60000` | 지연(ms) 범위 설정 |
| `POST /admin/fail?listing=7&upTo=10` | 매물 7의 접수번호 1~10은 FAIL/NG (승계 시연·QAS3용) |
| `POST /admin/fail-rate?value=0.7` | 무작위 탈락 비율 (QAS1 시험용) |
| `POST /admin/reset` | 모든 설정 초기화 |

기본값: 지연 40~60초, 탈락 0, 장애 없음.

---

## 10. 측정용 로그 (테스트가 이 줄을 읽는다)

모든 서버는 아래 형식의 줄을 로그 파일(`/var/log/jeonse/<서버>.log`, 로컬은 콘솔)에 남긴다. 시각은 epoch 밀리초.

```
EVENT <TYPE> at=<epochMillis> server=<hostname> app=<applicationId> listing=<listingId> <추가값>
```

| TYPE | 남기는 곳 | 추가값 |
|---|---|---|
| VERDICT_SAVED | PipelineExecutor (저장 직후) | verdict= |
| VERDICT_RESENT | PipelineExecutor | attempt=, reason= |
| VERDICT_SEND_FAILED | PipelineExecutor | |
| CONFIRM_DONE | ConfirmService.onVerdict (응답 직전) | |
| CONFIRMED / TURN_PASSED | ConfirmService | turn= |
| VERIFY_STARTED | VerificationStarter | receipt= |
| NOTIFY | NotificationService | message= |
| CONFIG_REJECTED / CONFIG_RELOADED | PipelineExecutor | |
| BREAKER_OPEN / BREAKER_CLOSED | CircuitBreaker | |

EC2는 Amazon Time Sync로 시계가 맞춰져 있어 서버끼리 시각을 비교할 수 있다.

---

## 11. Keycloak 22 설정 (콘솔에서 사람이 함, 코드 아님)

### 11-1. 실행 (SSO 서버)
```
KEYCLOAK_ADMIN=admin KEYCLOAK_ADMIN_PASSWORD=<환경변수> \
bin/kc.sh start-dev --http-port=8080 --proxy=edge --hostname-strict=false
```
관리 콘솔은 SSH 터널로만 연다: `ssh -L 8081:localhost:8080 ec2-user@<SSO IP>` → 브라우저 `http://localhost:8081`

### 11-2. 콘솔 순서
1. Realm 만들기: `jeonse`
2. Clients → Create: Client ID `jeonse-web`, OpenID Connect, **Client authentication OFF**, Standard flow ON
   - Valid redirect URIs: `http://<External L4 DNS>/*` (로컬은 `http://localhost/*`)
   - Web origins: `+`
3. Clients → `jeonse-web` → Client scopes → `jeonse-web-dedicated` → Add mapper → By configuration → **User Attribute**
   - Name/User Attribute/Token Claim Name: `user_id`, Claim JSON Type: `long`, Add to access token ON, Add to userinfo ON
4. Users → Add user `test1` ~ `test5` → Credentials에서 비밀번호(Temporary OFF) → Attributes에 `user_id` = 1~5

### 11-3. 확인
- 브라우저로 `http://<External L4 DNS>/apply.html` → 로그인 화면 → test1 로그인 → 신청이 됨

### 11-4. 반나절 넘게 막히면 (임시)
- Nginx의 `/api/`에서 `auth_request`를 주석 처리하고, WAS는 `spring.profiles.active=demo`일 때만 `X-Demo-User` 헤더로 userId를 받는다.
- **품질 테스트(QAS1, QAS2)에는 로그인이 끼지 않으므로** 테스트는 계속 진행할 수 있다. 시간이 나면 되돌린다.

---

## 12. AWS 구축 (배치도 그대로)

### 12-1. 만들 것 (리전 `ap-northeast-2`, 기본 VPC, 가용영역 2a·2c)

| 배치도 | AWS 리소스 | 사양 |
|---|---|---|
| External L4 | ALB (internet-facing), 리스너 HTTP 80 → 대상 그룹 `tg-fg`(Front Gateway 2대:80, 헬스체크 `/apply.html`) | |
| Front Gateway 서버 1·2 | EC2 ×2 (2a, 2c) | t3.small, Amazon Linux 2023, Nginx |
| SSO 서버 | EC2 | t3.small, Java 17, Keycloak 22.0.x |
| WAS 서버 1·2·3 | EC2 ×3 (2a, 2c, 2a) | t3.medium, Java 17, `was.jar` |
| Internal L4 | ALB (internal), 리스너 HTTP 80, 규칙 `/internal/*` → `tg-was`(WAS 3대:8080) | 헬스체크 `/actuator/health`, **간격 5초, 정상 2회, 비정상 2회, 타임아웃 2초**, 등록 취소 지연 5초 |
| External Gateway 서버 | EC2 | t3.small, Java 17, `gateway.jar` |
| DB 주·예비 | RDS MySQL **8.4 (최신 마이너)**, Multi-AZ | db.t3.medium, gp3 20GB, DB 이름 `jeonse`, 퍼블릭 접근 OFF, 삭제 방지 OFF |
| 설정 저장소 | S3 버킷 `jeonse-fe-config-<무작위>` | validators.yaml, policy.yaml |
| (테스트) Mock 서버 | EC2 | t3.micro, `mock.jar`. **테스트 스크립트도 여기서 실행 (Test Node)** |

IAM 역할 `jeonse-ec2-role`: 위 버킷의 `s3:GetObject`만. WAS 3대에 붙인다.

### 12-2. 보안 그룹 (필요한 것만 연다)

| 그룹 | 들어오는 것 |
|---|---|
| sg-alb-ext | 80 ← 0.0.0.0/0 |
| sg-fg | 80 ← sg-alb-ext, 22 ← 팀 IP |
| sg-sso | 8080 ← sg-fg, 22 ← 팀 IP |
| sg-was | 8080 ← sg-fg, sg-alb-int, sg-mock, 22 ← 팀 IP |
| sg-alb-int | 80 ← sg-was, sg-gw |
| sg-gw | 8080 ← sg-was, sg-mock, 22 ← 팀 IP |
| sg-mock | 8080 ← sg-was, sg-gw, 22 ← 팀 IP |
| sg-rds | 3306 ← sg-was, sg-gw, sg-mock |

### 12-3. 스크립트
- `infra/create.sh`: 위 리소스를 AWS CLI로 만들고, 주소·IP를 `infra/outputs.env`에 저장. **이미 있으면 건너뛰기**(다시 실행해도 안전하게).
- `infra/destroy.sh`: 전부 삭제. RDS는 최종 스냅샷 없이, S3는 비운 뒤 삭제. 마지막에 남은 리소스를 조회해 출력.
- 두 스크립트 맨 위에 **만드는/지우는 리소스 목록을 주석으로** 쓴다 (사람이 배치도와 비교함).
- **비용 한도: 프로젝트 전체 5만 원(최대 6만 원).** 배치도 전체를 켜면 시간당 약 0.6달러(800~900원)라 약 55~60시간만 쓸 수 있다. 그래서 테스트하는 날에만 `create.sh`, 끝나면 **그날 `destroy.sh`**. `create.sh` 실행 전에 AWS 예산 알림(2만 원, 4만 원)이 있는지 확인하는 단계를 넣는다.

### 12-4. 배포 (`infra/deploy.sh`)
1. `./gradlew :was:bootJar :gateway:bootJar :mock:bootJar`
2. `outputs.env`의 IP로 nginx.conf, validators.yaml의 자리표시자(WAS1_IP, SSO_IP, EXTERNAL_GATEWAY, MOCK) 바꾸기 → yaml 2개를 S3에 올리기
3. `scp`로 jar·html·nginx.conf 복사, `schema.sql`·`seed.sql`을 RDS에 적용(Mock 서버에서 mysql 클라이언트로)
4. 서버마다 systemd 서비스(`jeonse-was`, `jeonse-gateway`, `jeonse-mock`, `keycloak`, `nginx`) 등록·시작. 비밀값은 `/etc/jeonse.env`(권한 600)
5. 각 서버 `curl localhost:8080/actuator/health` 확인

---

## 13. 품질 테스트 스크립트 (`test/`)

### 13-1. 공통
- 사람의 PC에서 `test/qas1_run.sh 20`처럼 실행. 부하 발생과 DB 조회는 **Mock 서버(Test Node)에서 ssh로** 실행.
- 결과는 `test/results/qas1_<날짜시각>.csv`, `qas2_…csv`
- `test/analyze.py <csv>`: 회차별 표(Markdown)와 그래프(PNG, 기준선 포함), 합격 회차 수를 출력

### 13-2. QAS1 (`qas1_run.sh N`) — 확정 서버 장애 중 확정
회차 i마다:
1. DB 초기화: 매물 1~50의 `listing`, `receipt_counter`, `application` 초기화
2. Mock: `latency min=1000 max=2000`, `fail-rate 0.7` (판정이 계속 들어오게)
3. Test Node에서 매물 1~50에 40건씩 신청(WAS에 직접 `POST /api/applications`, `X-Demo-User`가 아니라 테스트용 JWT payload 사용)
4. 20초 기다림 (판정 흐름이 안정되게)
5. `T0` 기록 → WAS `((i-1) % 3) + 1`번에서 `sudo systemctl kill -s SIGKILL jeonse-was`
6. 60초 관찰
7. 살아 있는 WAS 2대의 로그에서 `VERDICT_SAVED`(T0 ≤ at < T0+10초)와 같은 app의 `CONFIRM_DONE`을 짝지어 `지연 = CONFIRM_DONE.at − VERDICT_SAVED.at`. **회차 값 = 가장 긴 지연** (짝이 없는 판정이 있으면 회차 값 = 무한대 = 실패)
8. 죽인 WAS 다시 시작 → 헬스체크 정상까지 대기
9. CSV 한 줄: `run, killed_was, t0, verdicts, max_delay_s, resent_count, pass(≤20)`

### 13-3. QAS2 (`qas2_run.sh N`) — 등기부 장애 후 복구
회차 i마다:
1. `pending_request` 비우기, 신청 4,800건을 DB에 직접 넣기(매물 1~200 × 24건), Mock `reset`
2. Mock `registry/down`
3. Test Node에서 `POST /gateway/registry` 4,800건을 초당 50건으로 보냄 → 처음 10여 건이 실패하면 차단기가 열리고 모두 보류됨. 보류 수가 4,800인지 확인, 그때의 최대 `request_id`를 기록
4. Mock `latency 40000~60000`, `registry/up?errorRate=0.05` → **`T_rec` 기록**
5. 복구 중에도 새 요청을 초당 4건씩 계속 보냄 (재는 대상 아님, F3 확인용)
6. 1초마다 `SELECT COUNT(*) FROM pending_request WHERE request_id <= <3번의 최대값> AND status <> 'DONE'` → 0이 되면 `T_end`
7. 900초가 지나도 0이 안 되면 실패로 기록하고 다음 회차
8. CSV 한 줄: `run, t_rec, t_end, recovery_s, pass(≤600)`

---

## 14. 완료 기준 (각 단계를 끝냈다고 말하기 전에 확인)

| 기능·품질 | 자동 테스트 (src/test 또는 test/) |
|---|---|
| F2 | 같은 매물에 동시에 100건 → 접수번호 1~100, 겹침·빠짐 없음 |
| F1 | 4번 PASS가 3번 판정보다 먼저 와도 4번이 먼저 확정되지 않음, 3번 FAIL 뒤 4번 확정 |
| F4 | 확정 뒤 같은 매물의 `markStarted`가 0행, 늦게 온 PASS로 확정이 바뀌지 않음 |
| 세트 3 | 연속 탈락 0·1·2·3 → K가 2·3·4·5 |
| 세트 2·F3 | 차단기 열림 → 보류 → 복구 → 앞에서부터 재전송, 보류가 남아 있을 때 새 요청도 보류 |
| 세트 4·F5 | validators.yaml에 버전 2 단계를 추가하고 policy를 2로 → 이후 신청만 5단계, 잘못된 yaml은 거부되고 이전 설정 유지 |
| 세트 1 | WAS 1대를 죽여도 다른 WAS로 재전송되어 처리됨 (로컬: docker-compose로 WAS 3개) |

---

## 15. 구현 순서 (한 번에 하나씩)

1. 뼈대: 2장 구조 + 3장의 24개 클래스 빈 껍데기 + Gradle 멀티 모듈
2. DB: 4장 SQL, docker-compose에 MySQL 8.4
3. 접수: 5-1 + F2 테스트
4. 검증·확정·검증 시작: 5-2, 5-3, 5-4 + 9장 Mock + F1·F4·세트 3 테스트
5. 등기부 차단: 5-5 (gateway 모듈) + 세트 2·F3 테스트
6. 결과 조회·화면: 5-6, 7장
7. 로그인·입구: 8장, 11장 (docker-compose에 Nginx, Keycloak 22)
8. 측정 로그·시험 도구: 10장, 13장 (로컬에서 QAS1 1회)
9. AWS: 12장 (스크립트를 만들고 **사람이 읽은 뒤** 실행)

각 단계가 끝나면: 만든 파일 목록, 3장 표와 다른 점(없어야 함), 실행 방법, 테스트 결과를 보고한다.
