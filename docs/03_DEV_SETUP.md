# 03_DEV_SETUP.md

# 로컬 개발 환경 설정

---

# 1. 사전 요구사항

| 항목 | 버전 |
| -------- | ------------ |
| Node.js | 22 LTS |
| MySQL | 8.4 |
| Git | 최신 버전 |

---

# 2. 저장소 클론

```bash
git clone https://github.com/trisakion0500/gm_platform.git
cd gm_platform
npm install
```

루트 `npm install`은 `server`/`client`와 별개로 필요하다 — `devDependencies`의 `husky`를 설치하고 `prepare` 스크립트가 `.husky/pre-commit`(커밋 전 크리덴셜 스캔 훅)을 활성화한다. 건너뛰어도 개발 자체는 가능하지만, 실수로 크리덴셜을 커밋하는 걸 막아주는 훅이 걸리지 않는다.

---

# 3. 데이터베이스 초기화

## 3.1 DB 생성

MySQL 클라이언트에서 실행한다. `gm_platform`(메인)과 `gm_platform_log`(감사 로그 전용) 두 개를 만든다 — 두 DB는 물리적으로 다른 MySQL 인스턴스/서버에 있어도 되도록 설계돼 있다(로컬 개발에서는 같은 인스턴스에 스키마만 분리해도 무방).

```sql
CREATE DATABASE gm_platform
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_ai_ci;

CREATE DATABASE gm_platform_log
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_ai_ci;

USE gm_platform;
```

## 3.2 테이블 생성 및 초기 데이터

```bash
mysql -u root -p gm_platform < database/tables/all_tables.sql
```

실행 결과로 아래 초기 데이터가 삽입된다.

| 테이블 | ID | code | name | 비고 |
| ------- | -- | ---- | ---- | ---- |
| company | 1 | `ADMIN` | Administrator Company | — |
| company | 2 | `DEV` | Developer Company | — |
| project | 1 | `ADMIN_PROJECT` | Administrator Company Default Project | company_id=1 |
| project | 2 | `DEV_PROJECT` | Developer Company Default Project | company_id=2 |
| user | 1 | `sa` | Super Admin | pw=`1234`, company=1, project=1, role=SUPER_ADMIN(10) |
| user | 2 | `dev` | Developer | pw=`1234`, company=2, project=2, role=DEVELOPER(20) |
| user | 3 | `apv` | Approver | pw=`1234`, company=2, project=2, role=APPROVER(30) |
| user | 4 | `op` | Operator | pw=`1234`, company=2, project=2, role=OPERATOR(40) |

## 3.3 스토어드 프로시저 및 함수 생성

```bash
mysql -u root -p gm_platform < database/functions/all_functions.sql
mysql -u root -p gm_platform < database/procedures/all_procedures.sql
```

`database/functions/all_functions.sql`은 `database/functions/*.sql`(함수 5개: `FN_GET_PROJECT_ROLE_CODE`/`FN_HAS_COMPANY_ROLE`/`FN_HAS_PROJECT_ROLE`/`FN_IS_PROJECT_DEVELOPER`/`FN_IS_SUPER_ADMIN`)을, `database/procedures/all_procedures.sql`은 `database/procedures/*.sql`(SP 68개)을 각각 알파벳순으로 이어붙인 통합 스크립트다(`all_tables.sql`과 동일 패턴). 프로시저가 내부에서 함수를 참조하므로 함수를 먼저 생성한다.

이 단계를 건너뛰면 테이블만 있고 SP/함수가 없는 상태가 되어, `callSP()`를 거치는 모든 API 호출이 `Table/Procedure doesn't exist` 오류로 실패한다.

## 3.4 로그 DB 초기화 (`gm_platform_log`)

감사 로그(`log_audit`)는 메인 DB가 아닌 별도 DB에 산다 — `database_log/`가 그 전용 스크립트 모음이다. 3.1에서 만든 `gm_platform_log`에 실행한다.

```bash
mysql -u root -p gm_platform_log < database_log/tables/all_log_tables.sql
mysql -u root -p gm_platform_log < database_log/functions/all_functions_log.sql
mysql -u root -p gm_platform_log < database_log/procedures/all_procedures_log.sql
```

`database_log/functions/all_functions_log.sql`(`FN_HAS_LOG_AUDIT_ACCESS`)·`database_log/procedures/*.sql`은 메인 DB의 어떤 테이블·함수(`FN_HAS_PROJECT_ROLE` 등)도 참조하지 않는다 — 물리적으로 접근할 수 없는 DB이기 때문이다. 대신 조회 권한 판정(호출자가 어떤 프로젝트의 로그를 볼 수 있는지)은 서버(`logAudit.service.ts`)가 메인 DB를 먼저 조회해 계산한 뒤 파라미터로 넘긴다. 3.3(메인 DB)과는 완전히 독립적이라 순서를 바꿔도 무방하지만, 이 섹션 안에서는 프로시저가 `FN_HAS_LOG_AUDIT_ACCESS`를 참조하므로 함수를 먼저 생성해야 한다.

이 단계를 건너뛰면 `log_audit` 테이블 자체가 없어 감사 로그 기록(`POST`/`PATCH` 계열 API 전체)과 조회(`GET /log-audits`)가 모두 실패한다 — 단, 감사 로그 기록은 fire-and-forget(`logAudit.service.ts`)이라 이 실패가 원래 API 응답 자체를 막지는 않는다. 함수 생성을 건너뛰면 테이블·프로시저는 정상이어도 조회(`GET /log-audits`, `GET /log-audits/:id`)가 `FUNCTION FN_HAS_LOG_AUDIT_ACCESS does not exist` 오류로 실패한다.

---

# 4. 백엔드 설정

## 4.1 패키지 설치

```bash
cd server
npm install
```

## 4.2 환경변수 설정

`server/.env` 파일을 생성하고 아래 항목을 설정한다.

```env
NODE_ENV=development

DB_HOST=127.0.0.1
DB_PORT=3306
DB_USER=root
DB_PASSWORD=your_db_password
DB_NAME=gm_platform

# mysql2 풀 커넥션 수(인스턴스당) — 생략 시 기본값 10. 스케일아웃 시 총 커넥션 = 이 값 × 인스턴스 수이므로 MySQL max_connections와 맞춰 조정
DB_CONNECTION_LIMIT=10

# 부팅 시 MySQL 최초 연결 확인을 지수 백오프로 재시도할 최대 누적 시간(ms) — 생략 시 기본값 60000(1분)
# DB_BOOT_RETRY_MAX_MS=60000

# DB 접속은 항상 TLS로 한다(mysql2 3.27부터 비TLS 접속에서 caching_sha2_password 전체 인증에 필요한
# 서버 공개키 조회가 기본으로 막힘). CA 인증서 경로를 주면 서버 인증서 체인을 검증한다. DB_HOST가
# localhost/127.0.0.1/::1(루프백)이면 생략 가능(암호화만, 검증은 생략) — 루프백이 아니면 기동이 막힌다.
# DB_SSL_CA=/path/to/ca.pem

# log_audit 전용 DB(3.4에서 만든 gm_platform_log) — 메인 DB와 같은 VM/인스턴스라는 보장이 없어 완전히 별도 설정으로 관리
LOG_DB_HOST=127.0.0.1
LOG_DB_PORT=3306
LOG_DB_USER=root
LOG_DB_PASSWORD=your_log_db_password
LOG_DB_NAME=gm_platform_log
LOG_DB_CONNECTION_LIMIT=10
# LOG_DB_SSL_CA도 DB_SSL_CA와 동일한 규칙
# LOG_DB_SSL_CA=/path/to/log_ca.pem

JWT_SECRET=your_jwt_secret_key
JWT_ACCESS_EXPIRES_IN=30m
JWT_REFRESH_EXPIRES_IN=7d

ENCRYPTION_KEY=your_64_char_hex_encryption_key

CORS_ALLOWED_ORIGINS=http://localhost:5173

PORT=3000

LOG_DEBUG_ERRORS=false

SWAGGER_ENABLED=true

# API 실행(S2S) 호출 타임아웃(ms) — 생략 시 기본값 10000
API_EXECUTION_TIMEOUT_MS=10000

# 로그인/회원가입 브루트포스 방지 리미터 — 생략 시 기본값 15분(900000)/10회
LOGIN_RATE_LIMIT_WINDOW_MS=900000
LOGIN_RATE_LIMIT_MAX=10

# 만료된 user_session 정리 크론 표현식 — 생략 시 기본값 매일 새벽 4시(0 4 * * *)
SESSION_CLEANUP_CRON=0 4 * * *

# api_index_sync_queue(아웃박스) 폴링 주기(ms) — RAG_ENABLED=true일 때만 워커가 동작. 생략 시 기본값 15000(15초)
API_INDEX_SYNC_INTERVAL_MS=15000

# log_audit_index_sync_queue(아웃박스) 폴링 주기(ms) — RAG_ENABLED=true일 때만 워커가 동작. 생략 시 기본값 15000(15초)
LOG_AUDIT_INDEX_SYNC_INTERVAL_MS=15000

# 로그인 리미터 등 캐시성 기능의 Redis 사용 여부 — false(기본)면 인메모리로 폴백(스케일아웃 시 인스턴스별로 분리됨)
REDIS_ENABLED=false
REDIS_HOST=127.0.0.1
REDIS_PORT=6379
REDIS_PASSWORD=your_redis_password
REDIS_KEY_PREFIX=gm:

# rag_server(문서/API 정의/감사로그 자연어 검색) 연동 여부 — false(기본)면 검색 라우트·아웃박스 워커 자체가 등록되지 않는다(rag_server 실행 없이도 정상 기동)
RAG_ENABLED=false
RAG_BASE_URL=http://127.0.0.1:3200
# rag_server의 RAG_API_KEY와 동일한 값. 미설정 시(로컬 개발용) 헤더 없이 호출한다
RAG_API_KEY=
```

`ENCRYPTION_KEY`는 `phone_number` 등 개인정보를 AES-256-GCM으로 암호화하는 데 사용하는 32바이트 hex 키다. 아래 명령으로 생성한다.

```bash
npm run keygen
```

출력된 64자리 hex 문자열을 그대로 `ENCRYPTION_KEY`에 붙여넣는다. 이 키가 없거나 바뀌면 기존에 암호화된 `phone_number` 값을 복호화할 수 없으므로, 팀원 간 공유 시 안전한 채널로 전달한다.

### 4.2.1 시드 계정 phone_number 정합성

`all_tables.sql`의 시드 데이터(`sa`/`dev`/`apv`/`op`)는 원 저장소의 `ENCRYPTION_KEY`로 암호화된 `phone_number` 값을 포함한다.
위에서 새 키를 생성했다면 이 값들은 복호화되지 않으므로, DB 초기화 직후 아래 명령으로 정리한다.

```bash
npm run fix-seed-phone
```

복호화 실패한 시드 계정만 골라 `000-0000-0000`으로 재암호화한다(실제 사용자 데이터는 대상 아님).

**`fix-seed-phone`은 빈 DB(방금 `all_tables.sql` 시드만 적재한 상태)에서만 쓴다.** `user.phone_number`/`project.api_key`가 이미 운영 데이터로 채워진 기존 DB에는 쓰지 않는다 — 이 스크립트는 복호화 실패 원인(키 불일치 vs 구버전 포맷)을 구분하지 않고 실패한 값을 전부 더미로 덮어쓰므로, 기존 DB에서 돌리면 정상적인 사용자 전화번호까지 더미값으로 사라진다. 기존 DB는 반드시 아래 4.2.2의 마이그레이션을 먼저 거친다.

### 4.2.2 기존 DB의 AES-256-CBC → AES-256-GCM 전환

`user.phone_number`/`project.api_key`는 과거 AES-256-CBC로 암호화돼 있었고, 서버 실행 코드(`utils/crypto.ts`)는 이제 AES-256-GCM("v2:" 접두어) 형식만 읽는다. 이미 운영 중인 DB(시드가 아니라 실제 데이터가 쌓인 DB)는 서버를 새 버전으로 올리기 전에 아래 순서로 전환해야 한다 — 순서를 건너뛰면 복호화가 전부 실패하거나(서버 기동 후 로그인/API 실행 장애), API 실행이 `project_id` 누락으로 실패한다(아래 SP 재적용 항목 참고).

1. **DB 백업** — 되돌릴 수 있는 지점을 먼저 만든다.
2. **서버 중지** — 마이그레이션 도중 다른 프로세스가 같은 행을 변경하지 않도록 한다.
3. **바뀐 SP 2개 적용** — `database/procedures/SP_CREATE_API_EXECUTION.sql`, `database/procedures/SP_APPROVE_API_EXECUTION.sql`(또는 `all_procedures.sql` 전체)을 먼저 재적용한다. 이 두 SP는 `project_id`를 최종 SELECT에 추가로 반환하도록 바뀌었다 — **이 SP 적용을 빠뜨리면** 서비스 레이어가 `api_key` 복호화에 필요한 AAD(`"project.api_key:{project_id}"`)를 만들지 못해 `project_id`가 없는 채로 들어오고, 새 코드는 이를 SP 미적용으로 간주해 해당 실행을 즉시 FAILED 처리한다(서버 로그에 `SP_CREATE_API_EXECUTION/SP_APPROVE_API_EXECUTION must be redeployed` 메시지가 남아 원인을 바로 알 수 있다).
4. **마이그레이션 dry-run** — 아무것도 바꾸지 않고 대상 건수만 확인한다.
   ```bash
   npm run migrate-encryption
   ```
5. **마이그레이션 실행** — dry-run 결과가 예상과 맞으면 실제로 적용한다.
   ```bash
   npm run migrate-encryption -- --apply
   ```
   복호화 실패(또는 복호화는 됐지만 평문 형식이 기대와 다른) 행이 하나라도 있으면 아무것도 바꾸지 않고 해당 테이블+ID만 출력하고 종료한다 — `ENCRYPTION_KEY`가 맞는지 다시 확인한다. 이 분류 단계를 통과하면 실제 적용은 전체를 단 하나의 트랜잭션으로 묶어 처리한다 — 적용 도중(이 분류 단계 이후, 트랜잭션을 열기 전 사이) 다른 프로세스가 대상 행을 바꿨다면(서버를 이미 중지했다면 정상적으론 발생하지 않음) 그 행 하나만 건너뛰지 않고 이미 처리된 다른 행까지 포함해 전체를 롤백하고 종료 코드 1로 끝난다 — 이 경우 안전하게 다시 실행하면 된다(이미 v2로 바뀐 행은 건너뛰므로 재실행은 멱등하다).
6. **새 버전 서버 시작** — 여기서부터 서버는 v2(AES-256-GCM)만 읽고 쓴다.

**되돌리는 방법**: 마이그레이션 실행 후 문제가 발견되면, 서버를 다시 중지하고 1번에서 만든 백업으로 DB를 복원한 뒤 이전 버전의 서버(코드+SP)를 재기동한다 — 이 마이그레이션은 암호문을 다른 형식으로 바꿔 쓸 뿐 평문 자체는 보존하므로, 복원은 "백업으로 되돌리기"가 유일하고 안전한 방법이다(v2에서 v1으로 되돌리는 역방향 스크립트는 없음).

**한계**: `project.api_key`는 AAD에 `project_id`를 묶어 다른 프로젝트의 암호문을 옮겨 붙이면 복호화가 실패하지만, `user.phone_number`의 AAD는 고정 문자열(`"user.phone_number"`)이라 `user_id`를 포함하지 않는다(회원가입 시점엔 아직 `user_id`가 없어서다) — 따라서 DB에 직접 쓰기 권한이 있는 공격자가 서로 다른 사용자의 `phone_number` 암호문을 맞바꿔도 복호화 자체는 성공한다(값이 뒤바뀐 채로). AAD는 "다른 용도의 암호문을 옮겨 붙이는 실수/공격"만 막을 뿐, DB 쓰기 권한을 가진 내부자 위협에 대한 방어는 아니다.

### 4.2.3 기존 DB에 api_execution 멱등 키/다시 보내기 컬럼 추가

`api_execution`에 `idempotency_key`/`is_result_unknown`/`retry_count`/`retry_user_id`/`retried_at` 컬럼이 추가되고, `SP_RETRY_API_EXECUTION`이 신설됐다(상세는 `docs/11_API_SPEC_Part3.md` §11). 이미 운영 중인 DB는 서버를 새 버전으로 올리기 전에 아래 순서로 반영한다 — 순서를 건너뛰면 `idempotency_key` 컬럼이 없어 실행 자체가 실패한다.

1. **DB 백업** — 되돌릴 수 있는 지점을 먼저 만든다.
2. **서버 중지** — 마이그레이션 도중 다른 프로세스가 같은 행을 변경하지 않도록 한다.
3. **ALTER TABLE 적용**

   ```sql
   ALTER TABLE `api_execution`
     ADD COLUMN `idempotency_key` CHAR(36) DEFAULT NULL
       COMMENT '외부 서버 중복 처리 방지용 멱등 키(UUID) - SP_CREATE_API_EXECUTION에서 생성, 컬럼 추가 전 생성된 승인대기 건은 SP_APPROVE_API_EXECUTION이 승인 시점에 채움. 클라이언트 응답에는 노출하지 않음'
       AFTER `is_update_execution`,
     ADD COLUMN `is_result_unknown` TINYINT UNSIGNED NOT NULL DEFAULT 0
       COMMENT 'FAILED(50)가 결과를 확정할 수 없는 실패인지 여부 (0:확실한 실패 또는 성공, 1:타임아웃·무응답·5xx 등으로 결과 모름) - 1일 때만 다시 보내기 후보'
       AFTER `error_message`,
     ADD COLUMN `retry_count` INT UNSIGNED NOT NULL DEFAULT 0
       COMMENT '다시 보내기(재전송) 횟수'
       AFTER `is_result_unknown`,
     ADD COLUMN `retry_user_id` BIGINT UNSIGNED DEFAULT NULL
       COMMENT '마지막으로 다시 보낸 사용자 ID'
       AFTER `retry_count`,
     ADD COLUMN `retried_at` DATETIME DEFAULT NULL
       COMMENT '마지막 다시 보내기 일시'
       AFTER `executed_at`,
     ADD UNIQUE KEY `uq_idempotency_key` (`idempotency_key`),
     ADD KEY `ix_retry_user_id` (`retry_user_id`),
     ADD CONSTRAINT `fk_api_execution_retry_user` FOREIGN KEY (`retry_user_id`) REFERENCES `user` (`user_id`);
   ```

4. **바뀐 SP 적용** — `database/procedures/SP_CREATE_API_EXECUTION.sql`, `SP_APPROVE_API_EXECUTION.sql`, `SP_GET_API_EXECUTION.sql`, `SP_UPDATE_API_EXECUTION_RESULT.sql`과 신설된 `SP_RETRY_API_EXECUTION.sql`(또는 `all_procedures.sql` 전체)을 적용한다.
5. **새 버전 서버 시작.**

**이미 있던 행**: 컬럼 추가 시점에 존재하던 행은 `idempotency_key`가 `NULL`로 채워진다 — `SP_APPROVE_API_EXECUTION`이 승인 시점에 한해 비어 있으면 채워주므로, 이미 `APPROVED` 이후로 넘어간(`SUCCESS`/`FAILED`로 끝난) 과거 행은 끝까지 `NULL`로 남고 다시 보내기 대상이 될 수 없다(§11 조건에 `idempotency_key IS NOT NULL`이 포함됨). `all_tables.sql`을 다시 실행해 테이블을 새로 만들지 않는다 — `DROP TABLE`이 포함돼 있어 기존 데이터가 전부 삭제된다.

**되돌리는 방법**: 문제가 발견되면 서버를 다시 중지하고 1번에서 만든 백업으로 DB를 복원한 뒤 이전 버전의 서버(코드+SP)를 재기동한다.

## 4.3 실행

```bash
npm run dev
```

서버 기동 확인: `http://localhost:3000`

`SWAGGER_ENABLED=true`인 경우 API 문서 확인: `http://localhost:3000/api/docs`

---

# 5. 코드 스타일

## 5.1 Prettier

백엔드(server)는 Prettier를 사용한다. 별도 `.prettierrc` 설정 파일 없이 VSCode Prettier 익스텐션의 기본값을 따른다.

---

# 6. 프론트엔드 설정

## 6.1 패키지 설치

```bash
cd client
npm install
```

## 6.2 환경변수 설정

`client/.env` 파일을 생성하고 아래 항목을 설정한다.

```env
VITE_API_BASE_URL=http://localhost:3000/api
VITE_APP_NAME=GM Platform
VITE_FOOTER_COPYRIGHT=© 2026 GM Platform
VITE_APP_VERSION=v1.0.0
VITE_SUPPORT_EMAIL=trisakion@gmail.com
VITE_RAG_ENABLED=false
```

`VITE_RAG_ENABLED`은 서버 `RAG_ENABLED`와 반드시 같은 값으로 맞춘다 — 빌드타임 값이라 서버 설정이 나중에 바뀌어도 자동 반영되지 않는다(불일치 시 `true`/`false`인 쪽에 따라 메뉴는 보이는데 클릭하면 404가 나거나, 반대로 기능은 켜져 있는데 메뉴가 안 보이는 상태가 될 수 있다). `false`면 사이드바 메뉴에서 "문서 검색"이 빠지고 `/doc-search` 라우트 자체가 등록되지 않아 직접 URL로 접근해도 404 페이지로 처리된다.

## 6.3 실행

```bash
npm run dev
```

브라우저 확인: `http://localhost:5173`

---

# 7. 실행 확인

| 항목 | 확인 방법 |
| ----------- | --------------------------------------- |
| DB 연결 | 서버 기동 로그에서 DB 연결 성공 메시지 확인 |
| 로그인 | `sa` 계정(pw `1234`)으로 `/login` 접속 |
| SUPER_ADMIN | 로그인 후 `[관리]` 버튼 노출 확인 |
