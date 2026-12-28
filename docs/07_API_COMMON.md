# 07_API_COMMON.md

## 개요

본 문서는 GM-Tool API 공통 규약을 정의한다.

적용 구간

```text
Frontend ↔ GM Platform API
```

---

# 1. 인증 (Authentication)

## 1.1 Authorization 헤더 형식

인증이 필요한 모든 API 요청은 아래 헤더를 포함해야 한다.

```http
Authorization: Bearer {access_token}
```

`access_token` 은 `POST /auth/login` 또는 `POST /auth/refresh` 를 통해 발급받는다.

---

## 1.2 인증 불필요 API

아래 API 는 Authorization 헤더 없이 호출 가능하다.

```text
POST /auth/signup
POST /auth/login
POST /auth/refresh
GET  /health
```

---

## 1.3 토큰 만료 처리

Access Token 만료 시 `POST /auth/refresh` 로 재발급 후 요청을 재시도한다.

```text
요청
→ 10003 (Access Token 만료) 응답
→ POST /auth/refresh 로 신규 Access Token 발급
→ 요청 재시도
```

---

## 1.4 인증 검증 순서

모든 인증 필요 API 는 아래 순서로 검증한다.

```text
1. Authorization 헤더 존재 여부 확인
2. Access Token 유효성 검증
   - 서명 검증
   - 만료 검증
3. Session 확인 (user_session.status = 1)
4. User 상태 확인 (user.status = 1 : 가입승인)
```

---

## 1.5 인증 오류 응답

| result | 설명                  |
| ------ | --------------------- |
| 10003  | Access Token 만료     |
| 10004  | 로그인 필요           |
| 10007  | 사용중지 계정         |
| 10009  | 유효하지 않은 Session |

# 2. HTTP Status Code 정책

GM-Tool API는 HTTP Status Code와 Result Code를 함께 사용한다.

클라이언트는 HTTP Status Code와 Result Code를 모두 확인해야 한다.

---

## 2.1 Result Code 범위

| Range       | Description      |
| ----------- | ---------------- |
| 0           | Success          |
| 10000~19999 | Authentication   |
| 20000~29999 | Authorization    |
| 30000~39999 | Validation       |
| 40000~49999 | Rate Limit       |
| 50000~59999 | System           |

---

## 2.2 Validation 세부 범위

Validation 오류는 아래 범위를 사용한다.

| Range       | Description                |
| ----------- | -------------------------- |
| 30000~30999 | 입력값 오류                |
| 31000~31999 | 조회 대상 없음 (Not Found) |
| 32000~32999 | 중복 데이터 / 동시 수정 충돌 |

---

## 2.3 HTTP Status Code 매핑

| HTTP Status               | Result Range | Description            |
| ------------------------- | ------------ | ---------------------- |
| 200 OK                    | 0            | 정상 처리              |
| 400 Bad Request           | 30000~39999  | Validation             |
| 401 Unauthorized          | 10000~19999  | Authentication         |
| 403 Forbidden             | 20000~29999  | Authorization          |
| 404 Not Found             | 31000~31999  | Validation (Not Found) |
| 409 Conflict              | 32002        | Validation (동시 수정 충돌) |
| 429 Too Many Requests     | 40000~49999  | Rate Limit              |
| 500 Internal Server Error | 50000~59999  | System (50002·50003 제외 — 둘 다 503 Service Unavailable) |
| 503 Service Unavailable   | 50002~50003  | System (rag_server·Claude API 연동 실패) |

---

## 2.4 200 OK

정상 처리

예시

```json
{
  "result": 0,
  "data": {}
}
```

적용 대상

```text
조회 성공
등록 성공
수정 성공
상태변경 성공
로그인 성공
토큰 재발급 성공
```

---

## 2.5 400 Bad Request

입력값 오류

적용 Result 범위

```text
30000~30999
32000~32999 (32002 제외 — 32002는 409 Conflict)
```

예시

```text
필수값 누락
형식 오류
길이 초과
허용되지 않은 값
```

예시 응답

```json
{
  "result": 30001,
  "message": "Invalid parameter"
}
```

---

## 2.6 401 Unauthorized

인증 실패

적용 Result 범위

```text
10000~19999
```

예시

```text
로그인 필요
Access Token 만료
유효하지 않은 Token
유효하지 않은 Session
사용중지 계정
```

예시 응답

```json
{
  "result": 10004,
  "message": "Login required"
}
```

---

## 2.7 403 Forbidden

권한 부족

적용 Result 범위

```text
20000~29999
```

예시

```text
회사 접근 권한 없음
프로젝트 접근 권한 없음
승인 권한 없음
감사 로그 조회 권한 없음
```

예시 응답

```json
{
  "result": 20001,
  "message": "Permission denied"
}
```

---

## 2.8 404 Not Found

조회 대상 없음

적용 Result 범위

```text
31000~31999
```

Validation 범주에 포함된다.

예시

```text
회사 없음
프로젝트 없음
사용자 없음
API 없음
코드 그룹 없음
코드 항목 없음
감사 로그 없음
```

예시 응답

```json
{
  "result": 31001,
  "message": "User not found"
}
```

---

## 2.9 409 Conflict

낙관적 동시성 충돌 — 조회 이후 다른 요청이 먼저 데이터를 변경해 현재 요청을 반영할 수 없음

적용 Result 범위

```text
32002
```

예시

```text
프로젝트 연결 정보(api_base_url) 변경과 API 키 발급이 동시에 처리되어 반영 실패
```

예시 응답

```json
{
  "result": 32002,
  "message": "Concurrent modification"
}
```

---

## 2.10 429 Too Many Requests

요청 제한 초과

적용 Result 범위

```text
40000~49999
```

예시

```text
로그인/회원가입 IP당 요청 횟수 초과
```

예시 응답

```json
{
  "result": 40001,
  "message": "Too many requests"
}
```

---

## 2.11 500 Internal Server Error

시스템 오류

적용 Result 범위

```text
50000~59999 (50002·50003 제외 — 둘 다 503 Service Unavailable)
```

예시

```text
DB 오류
외부 시스템 호출 실패
예상하지 못한 예외
```

예시 응답

```json
{
  "result": 50000,
  "message": "Internal server error"
}
```

---

## 2.12 503 Service Unavailable

외부 AI/검색 서비스 연동 실패 — 네트워크 오류·타임아웃·모델 로딩 중 등, 사유 구분 없이 통일

적용 Result 범위

```text
50002~50003
```

예시

```text
rag_server(문서 검색) 다운/응답 없음
RAG_API_KEY 불일치 (GM Platform 서버 설정 문제)
Claude API(Anthropic) 연동 실패 — ANTHROPIC_API_KEY 미설정, 네트워크 오류, 타임아웃 등
```

예시 응답

```json
{
  "result": 50002,
  "message": "Doc search service unavailable"
}
```

```json
{
  "result": 50003,
  "message": "LLM request generation service unavailable"
}
```

---

## 2.13 오류 처리 원칙

GM-Tool은 비즈니스 오류를 HTTP 200으로 반환하지 않는다.

예시

```text
사용자 없음
→ 404 Not Found

권한 없음
→ 403 Forbidden
```

모든 비정상 상황은 적절한 HTTP Status Code와 Result Code를 함께 반환해야 한다.

---

# 3. Pagination 정책

## 3.1 적용 대상

| API                          | 설명           |
| ---------------------------- | -------------- |
| GET /companies               | 회사 목록      |
| GET /projects                | 프로젝트 목록  |
| GET /users                   | 사용자 목록    |
| GET /apis                    | API 목록       |
| GET /api-executions          | 실행 이력 목록 |
| GET /api-executions/pending  | 승인 대기 목록 |
| GET /log-audits              | 감사 로그 목록 |

## 3.2 미적용 대상 (전체 로드)

| API                                          | 표현 방식                  |
| -------------------------------------------- | -------------------------- |
| GET /user-roles                              | 유저 상세 하위 데이터그리드 |
| GET /apis/{api_id}/requests                  | API 상세 하위 데이터그리드 |
| GET /apis/{api_id}/responses                 | API 상세 하위 데이터그리드 |
| GET /projects/{project_id}/code-groups       | 데이터그리드               |
| GET /code-groups/{code_group_id}/items       | 데이터그리드               |
| GET /code-groups/{code_group_id}/active-items | 데이터그리드              |

## 3.3 요청 파라미터

| Name      | Required | Description               |
| --------- | -------- | ------------------------- |
| page      | Y        | 페이지 번호 (1부터 시작)  |
| page_size | Y        | 20/30/50/100 중 선택. 기본 20  |

## 3.4 응답 형식

```json
{
  "result": 0,
  "data": {
    "page": 1,
    "page_size": 20,
    "total_count": 100,
    "items": [
      { "...": "생략" }
    ]
  }
}
```

---

# 4. 배열 응답 정책

배열 타입 필드는 `null` 을 허용하지 않으며 데이터가 없을 경우 빈 배열 `[]` 로 반환한다.

예시

```json
{
  "result": 0,
  "data": {
    "api": { "...": "생략" },
    "requests": [],
    "responses": []
  }
}
```

---

# 5. 날짜/시간 형식

## 5.1 형식

```text
YYYY-MM-DD HH:mm:ss
```

예시

```text
2026-06-22 10:00:00
```

## 5.2 전송 방식

날짜/시간 값은 문자열(String)로 전송한다.

## 5.3 타임존 정책

API 요청/응답 및 데이터베이스 저장 시 타임존 변환을 수행하지 않는다.

서비스와 데이터베이스는 동일한 타임존 환경에서 운영한다.

---

# 6. 보안 정책

## 6.1 CORS 정책

허용 오리진은 환경변수로 관리하며, 미등록 오리진의 요청은 차단한다.

## 6.2 CSP (Content-Security-Policy) 정책

`helmet()`의 기본 정책을 그대로 사용한다.

```text
default-src 'self'; base-uri 'self'; font-src 'self' https: data:; form-action 'self';
frame-ancestors 'self'; img-src 'self' data:; object-src 'none'; script-src 'self';
script-src-attr 'none'; style-src 'self' https: 'unsafe-inline'; upgrade-insecure-requests
```

이 서비스는 순수 JSON API라 브라우저가 HTML로 렌더링할 대상이 없어 CSP가 실제로 무언가를 차단하는 상황은 거의 없다 — 프록시(nginx 등) 유무를 가정하지 않고 앱 레벨에서도 최소한의 보안 헤더를 갖추기 위한 방어적 설정이다.

`SWAGGER_ENABLED=true`(Swagger UI, HTML)일 때는 인라인 스크립트/스타일이 CSP에 막히므로 CSP만 비활성화하고 나머지 헤더(HSTS, X-Frame-Options, X-Content-Type-Options 등)는 그대로 유지한다.

## 6.3 Rate Limiting 정책

`POST /auth/login`, `POST /auth/signup`은 인증 없이 호출 가능한 API 중 반복 요청 시 실질적 피해(브루트포스)가 있는 유일한 엔드포인트라, IP 기준 요청 제한을 적용한다.

```text
기준   : IP당 windowMs 동안 max회
초과 시 : 429 Too Many Requests, result 40001
```

`windowMs`/`max`는 환경변수(`LOGIN_RATE_LIMIT_WINDOW_MS`, `LOGIN_RATE_LIMIT_MAX`)로 관리하며 생략 시 기본값은 15분/10회다.

알고리즘은 Fixed Window Counter를 사용한다(`express-rate-limit` 기본 구현). 윈도우 경계에서 최대 `max`의 2배까지 통과하는 경계 버스트가 이론상 가능하지만, 초 단위로 정밀하게 막아야 하는 시나리오가 아니라 로그인 브루트포스 방지 목적으로는 충분해 슬라이딩 윈도우 등 별도 라이브러리는 채택하지 않았다. `POST /auth/refresh`는 유효한 refresh_token 보유가 전제되어야 해 대상에서 제외한다.

## 6.4 세션 정리(Session Cleanup) 정책

`user_session`은 로그인마다 INSERT되고 로그아웃·비밀번호 변경·만료 시에는 `status`만 변경될 뿐 DELETE되지 않아, 정리 로직이 없으면 행이 무한정 누적된다.

```text
대상   : expired_at이 현재 시각보다 과거인 세션 (status 무관)
주기   : SESSION_CLEANUP_CRON (기본 "0 4 * * *", 매일 새벽 4시)
```

서버 기동 시(`app.ts`) `node-cron`으로 크론 잡을 등록하고(`server/src/jobs/sessionCleanup.job.ts`), `SP_CLEANUP_EXPIRED_SESSIONS`를 호출해 대상 행을 DELETE한다. `expired_at`은 로그인 시점에 `JWT_REFRESH_EXPIRES_IN`만큼 더한 절대 시각으로 이미 저장돼 있어, 이 SP는 만료 기간 값 자체를 알 필요 없이 `NOW()`와 비교만 하면 된다 — `JWT_REFRESH_EXPIRES_IN`을 바꿔도 SP 수정은 불필요하다. `status=1`(활성)이면서 아직 만료되지 않은 세션은 조건에 걸리지 않아 삭제되지 않는다.

### 6.4.1 인스턴스 간 중복 실행 방지

`node-cron`은 프로세스 로컬 스케줄러라 리더 선출·분산 락이 없다 — 스케일아웃으로 인스턴스를 여러 개 띄우면 각 인스턴스가 자기 스케줄러를 독립적으로 등록해, 같은 시각에 `SP_CLEANUP_EXPIRED_SESSIONS`가 인스턴스 수만큼 중복 실행된다(DELETE라 결과 자체는 틀리지 않지만 DB 부하 낭비).

`server/src/config/db.ts`의 `runExclusive(lockName, fn)`으로 크론 콜백을 감싸 MySQL advisory lock(`GET_LOCK`/`RELEASE_LOCK`, `SP_LOCK_ACQUIRE`/`SP_LOCK_RELEASE`)을 획득한 인스턴스만 실제로 정리를 수행하도록 한다. `timeout=0`(non-blocking)으로 시도해 이미 다른 인스턴스가 점유 중이면 대기 없이 즉시 포기하고 다음 스케줄을 기다린다 — Redis 등 별도 분산 락 인프라 없이 이미 쓰는 MySQL만으로 해결한 방식이다. `GET_LOCK`은 커넥션 세션에 종속되므로 `callSP`(pool이 매 호출마다 임의로 커넥션을 고름)를 못 쓰고 `pool.getConnection()`으로 커넥션 하나를 직접 뽑아 락 획득→작업→해제까지 유지한다.

## 6.5 S2S(Server-to-Server) 인증 정책

GM Platform이 외부 게임서버(`project.api_base_url`)를 호출할 때는 `X-API-Key` 헤더 하나로만 인증한다. 발급/재발급은 `POST /projects/:project_id/api-key`(SUPER_ADMIN, DEVELOPER)이며, 평문은 발급 응답에 1회만 노출되고 이후 조회는 `has_api_key`(발급 여부)만 반환한다. `api_base_url`을 변경하면 같은 트랜잭션에서 기존 키가 자동 폐기된다.

### 실행자 식별 헤더 (X-GM-*)

| 헤더 | 값 | 전송 조건 |
|---|---|---|
| `X-GM-Operator-Id` | 실행 요청자 `user_id`(승인 후 실행이어도 승인자가 아니라 원 요청자) | 항상 |
| `X-GM-Approver-Id` | 승인자 `user_id` | 승인을 거쳐 실행된 경우만 |
| `X-GM-Execution-Id` | `api_execution_id` | 항상 |
| `X-GM-Idempotency-Key` | `api_execution.idempotency_key`(UUID, 실행 생성 시 1회 발급) | 항상 |

게임서버가 감사 로그에 실행자를 남기기 위한 값이며 인증 수단이 아니다. 이름·로그인 ID 대신 숫자 `user_id`만 보내 외부 서버에 개인정보가 나가지 않게 한다. 값은 세션과 실행 이력에서만 채우고(`apiExecution.service.ts`의 `callExternalApi()`), `request_json`은 본문으로만 전달되므로 요청자가 덮어쓸 수 없다.

### X-GM-Idempotency-Key와 게임서버에 기대하는 동작

GM Platform은 타임아웃·연결 실패 등으로 결과를 확정하지 못한 실행을 같은 `X-GM-Idempotency-Key`로 다시 보낼 수 있다(`docs/11_API_SPEC_Part3.md` §11 다시 보내기). 게임서버가 이 값을 멱등 키로 활용해 같은 키의 재요청을 중복 처리하지 않도록 구현해야 중복 지급·중복 처리를 막을 수 있다 — GM Platform 쪽에서는 강제할 수 없는, 게임서버 구현에 의존하는 계약이다. 이 헤더를 지원하지 않는 게임서버는 재전송 시 중복 처리 위험을 그대로 안는다.

### HMAC-SHA256 서명 방식은 검토 후 도입하지 않기로 결정

게임서버 쪽 검증 로직을 GM Platform이 강제할 수 없는 구조다 — `test_game_server`는 검증 목적으로 우리가 직접 만들었지만, 실제 연동 대상인 외부 파트너의 게임서버 코드는 우리가 만들지 않는다. 검증을 받쳐주지 않는 상대는 결국 `X-API-Key` 단독 운영과 동일해진다. 여기에 실제 배포 환경에서는 TLS와 IP/PORT 화이트리스트로 두 시스템 간 연결을 이미 좁혀두는 것이 일반적이라, HMAC이 추가로 막아주는 잔여 위협("허용된 네트워크 안에서 TLS까지 뚫었지만 시크릿은 모르는 공격자")은 매우 좁다. 반면 스키마·SP·서비스 레이어 확장, raw body 바이트 일치, 클럭 동기화, 시크릿 별도 배포·보관 같은 새 실패 지점을 늘리는 비용은 크다고 판단했다.

자매 프로젝트 `coupon_platform`은 게임서버 → 쿠폰서버로 요청을 **받는** 입장이라 검증 로직을 자체 소유해 HMAC이 실질적 방어가 되지만, GM Platform은 게임서버로 요청을 **거는** 입장이라 구조 자체가 다르다.

---

# 7. Health Check

## Endpoint

```http
GET /health
```

## Permission

Anonymous (인증 불필요)

## Response

```json
{
  "result": 0,
  "data": {
    "status": "ok"
  }
}
```

## 용도

```text
서버 기동 확인
로드밸런서 헬스체크
배포 후 정상 기동 여부 확인
```

---

# 8. 입력값 형식 제약

| 필드             | 허용 문자                           | 길이       |
| ---------------- | ----------------------------------- | ---------- |
| `login_id`       | 영문 대소문자, 숫자, `_`, `.`, `-`  | 제한 없음(DB 컬럼 100자) |
| `password`       | 제한 없음                           | 4 ~ 72자   |
| `email`          | 이메일 형식                         | 최대 200자 |
| `user_name`      | 제한 없음                           | 최대 100자 |
| `phone_number`   | 제한 없음(서버에서 AES-256-GCM 암호화 저장) | 평문 기준 최대 20자 |
| `department`     | 제한 없음                           | 최대 100자 |
| `position`       | 제한 없음                           | 최대 100자 |
| `company_code`   | 영문 대소문자, 숫자, `_`, `.`, `-`  | 1 ~ 20자   |
| `company_name`   | 제한 없음                           | 최대 100자 |
| `project_code`   | 영문 대소문자, 숫자, `_`, `.`, `-`  | 1 ~ 20자   |
| `project_name`   | 제한 없음                           | 최대 100자 |
| `api_base_url`   | 제한 없음                           | 최대 255자 |
| `description`(company/project 공통) | 제한 없음         | 최대 1000자 |
| `api_code`       | 영문 대문자, 숫자, 언더스코어(`_`)  | 1 ~ 100자  |
| `code_group_code`| 영문 대문자, 숫자, 언더스코어(`_`)  | 1 ~ 100자  |
| `code_value`     | 영문 대문자, 숫자, 언더스코어(`_`)  | 1 ~ 100자  |

---

# 9. 전체 오류 코드 목록

## 10000 — Authentication

| 코드  | 설명                  |
| ----- | --------------------- |
| 10001 | 로그인 실패           |
| 10002 | 비밀번호 불일치       |
| 10003 | Access Token 만료     |
| 10004 | 로그인 필요           |
| 10005 | 가입승인대기          |
| 10006 | 가입반려              |
| 10007 | 사용중지 계정         |
| 10008 | Refresh Token 만료    |
| 10009 | 유효하지 않은 Session |

---

## 20000 — Authorization

| 코드  | 설명      |
| ----- | --------- |
| 20001 | 권한 없음 |

---

## 30000 — Validation (입력값)

| 코드  | 설명                 |
| ----- | -------------------- |
| 30001 | 필수 입력값 누락     |
| 30002 | 입력값 형식 오류     |
| 30003 | 허용되지 않은 값     |

---

## 31000 — Validation (Not Found)

| 코드  | 설명                    |
| ----- | ----------------------- |
| 31001 | 회사 없음               |
| 31002 | 프로젝트 없음           |
| 31003 | 사용자 없음             |
| 31004 | 코드 그룹 없음          |
| 31005 | 코드 아이템 없음        |
| 31006 | API 없음                |
| 31007 | API Request 파라미터 없음 |
| 31008 | API Response 파라미터 없음 |
| 31009 | API 실행 이력 없음      |
| 31010 | 감사 로그 없음          |

---

## 32000 — Validation (중복/충돌)

| 코드  | 설명                          |
| ----- | ----------------------------- |
| 32001 | 중복 데이터                   |
| 32002 | 동시 수정 충돌 (낙관적 동시성) |

---

## 40000 — Rate Limit

| 코드  | 설명           |
| ----- | -------------- |
| 40001 | 요청 제한 초과 |

---

## 50000 — System

| 코드  | 설명                  |
| ----- | --------------------- |
| 50000 | 시스템 오류(서버 내부 오류) |
| 50001 | 데이터베이스 오류(SP 내부 오류) |
| 50002 | rag_server 연동 실패 (HTTP 503, §2.12 참고) |
| 50003 | Claude API(Anthropic) 연동 실패 (HTTP 503, §2.12 참고) |

> 40000번대는 Rate Limit(40001) 전용이며 "State Transition" 용도로는 쓰지 않는다. `api_execution` 상태 전이 관련 오류(접근 불가·이미 처리된 요청 등)는 이력 존재 여부 자체를 노출하지 않기 위해 `31009`(API 실행 이력 없음)로 통일해서 반환한다 — CLAUDE.md "Execution SP 오류코드 정책" 참고.
