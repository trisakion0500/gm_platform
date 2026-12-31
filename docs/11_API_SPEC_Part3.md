# GM-Tool REST API Specification

# Part 3. API Execution / Approval Workflow

---

# 1. Overview

API 실행은 모두 `api_execution` 테이블을 기준으로 관리한다.

실행 이력은 물리 삭제하지 않는다.

모든 API 호출은 반드시 실행 이력이 생성된다.

게임 서버로 나가는 모든 외부 호출에는 `X-GM-Idempotency-Key`(UUID) 헤더가 함께 실린다 — 실행 생성 시점에 한 번 발급되어 재승인 없이 재전송되는 §11 다시 보내기에서도 동일한 값을 그대로 재사용한다. 타임아웃 등으로 결과를 확정할 수 없는 실패는 §12에서 설명하는 `is_result_unknown`으로 표시되며, 이 값이 1인 건만 §11로 같은 요청을 다시 보낼 수 있다.

---

# 2. Execution Status

| Value | Status   |
| ----- | -------- |
| 10    | PENDING  |
| 20    | APPROVED |
| 30    | REJECTED |
| 40    | SUCCESS  |
| 50    | FAILED   |
| 60    | CANCELED |

APPROVED(20)는 두 가지 경우를 모두 포함한다 — `approve_user_id`가 `NULL`이면 즉시실행(승인 없이 바로 외부 호출을 기다리는 중)이고, 값이 있으면 승인을 거쳐 외부 호출을 기다리는 중이다.

---

# 3. Execution Permission & State Transition

## 3.1 실행 권한 및 상태 전이 규칙

| 조건 | 결과 |
| ---- | ---- |
| `is_required_approval = 0` + 모든 역할 | 즉시 실행 |
| `is_required_approval = 1` + SUPER_ADMIN / DEVELOPER / APPROVER | 즉시 실행 (승인 단계 생략) |
| `is_required_approval = 1` + OPERATOR | PENDING 생성 후 승인 대기 |

---

## 3.2 상태 전이 다이어그램

즉시 실행(§3.1 표의 위 두 조건)과 승인 필요(OPERATOR + `is_required_approval=1`) 경로를 함께 표시한다.

```mermaid
stateDiagram-v2
    [*] --> APPROVED : 즉시 실행(SP_CREATE_API_EXECUTION, approve_user_id=NULL)
    [*] --> PENDING : 승인필요(OPERATOR, SP_CREATE_API_EXECUTION)

    PENDING --> APPROVED : 승인 (SA/DEV/APPROVER)
    PENDING --> REJECTED : 반려 (SA/DEV/APPROVER)
    PENDING --> CANCELED : 취소(본인)

    APPROVED --> SUCCESS : HTTP 호출 성공
    APPROVED --> FAILED : HTTP 호출 실패

    FAILED --> APPROVED : 다시 보내기(is_result_unknown=1만, §11) - 재승인 없음

    SUCCESS --> [*]
    FAILED --> [*]
    REJECTED --> [*]
    CANCELED --> [*]
```

즉시 실행(§3.1 표의 위 두 조건)은 처음부터 APPROVED(20, `approve_user_id=NULL`)로 생성돼 PENDING(10)을 거치지 않는다 — 외부 호출 응답을 기다리는 동안 승인 대기 목록에 노출되거나 승인/반려/취소가 끼어드는 일이 없다(세 전이 모두 PENDING(10)에서만 가능하도록 이미 제한돼 있어 자동으로 제외된다). 이전에는 즉시 실행도 일단 PENDING으로 INSERT된 뒤 바로 HTTP 호출로 이어져, 그 사이 승인 대기 목록에 노출되고 승인(중복 호출 위험)·반려·취소(외부에서는 처리됐는데 이력만 종결되는 불일치)가 끼어들 수 있는 버그가 있었다 — 지금은 생성 시점에 바로 APPROVED로 INSERT해 이 경로 자체를 없앴다.

FAILED에서 APPROVED로 되돌아가는 전이는 §11의 다시 보내기 전용이며, `is_result_unknown=1`(결과를 확정할 수 없는 실패)인 건만 가능하다. 재승인 절차 없이 바로 HTTP 호출로 이어진다(승인자는 원래 승인자로 유지 — 즉시 실행이었던 건은 `approve_user_id=NULL`도 그대로 유지된다).

**한계**: APPROVED(20) 상태로 외부 호출을 기다리는 동안 서버가 죽으면 그 건은 20에 영구히 남는다. 다시 보내기 대상은 FAILED(50)뿐이라 이 상태에서는 자동 복구되지 않으므로, 외부 게임서버가 실제로 처리했는지 운영자가 직접 확인해야 한다.

---

## 3.3 SP 흐름 다이어그램

```mermaid
flowchart TD
    A["SP_CREATE_API_EXECUTION<br/>status = 10 (PENDING)"] --> B{is_immediate?}
    B -->|"1 (승인 불필요 or SA/DEV/APPROVER)"| C[HTTP 호출]
    B -->|"0 (OPERATOR + 승인필요)"| D["SP_GET_API_EXECUTION_PENDING<br/>status = 10"]

    D --> E{처리}
    E -->|"승인 (SA/DEV/APPROVER)"| F["SP_APPROVE_API_EXECUTION<br/>status = 20 (APPROVED)"]
    E -->|반려| G["SP_REJECT_API_EXECUTION<br/>status = 30 (REJECTED)"]
    E -->|"취소 (본인)"| H["SP_CANCEL_API_EXECUTION<br/>status = 60 (CANCELED)"]

    F --> C
    C --> I{HTTP 결과}
    I -->|성공| J["SP_UPDATE_API_EXECUTION_RESULT<br/>status = 40 (SUCCESS)<br/>is_result_unknown = 0"]
    I -->|"확실한 실패(4xx/result≠0)"| K["SP_UPDATE_API_EXECUTION_RESULT<br/>status = 50, is_result_unknown = 0"]
    I -->|"결과 모름(타임아웃/무응답/5xx)"| L["SP_UPDATE_API_EXECUTION_RESULT<br/>status = 50, is_result_unknown = 1"]

    L --> M["SP_RETRY_API_EXECUTION<br/>status = 20 (재승인 없음)"]
    M --> C
```

---

# 4. Execute API

## Endpoint

```http id="e11"
POST /apis/{api_id}/execute
```

### Permission

- SUPER_ADMIN
- DEVELOPER
- APPROVER
- OPERATOR

---

### Request

request_json 은 반드시 저장한다.

```json id="e12"
{
  "request_json": {
    "...": "생략"
  },
  "is_update": 0
}
```

`is_update`(선택, 기본 0) — 1이면 response_view_type=3(EDITABLE_GRID) 편집 그리드의 저장 버튼 전용 호출로 처리한다. `api.endpoint` 대신 `api.update_endpoint`를 호출 대상으로 삼으며, response_view_type != 3 이거나 `update_endpoint` 미설정이면 30003을 반환한다. 같은 api_id를 그대로 재사용해 승인/이력/감사 파이프라인을 조회 실행과 동일하게 공유한다(별도 저장 전용 API 등록 불필요).

---

### Validation

- API 존재
- API status=1
- api_stage 에 따른 역할 접근 권한 확인 — SUPER_ADMIN 외에는 세션 `role_code`(가진 프로젝트 중 최고 권한)가 아니라 **대상 프로젝트에 대한 실제 활성 `user_role`**을 `SP_CREATE_API_EXECUTION`이 재조회해서 판정한다(`api_execution→api→project` 조인). 다른 프로젝트에서 얻은 권한으로 이 프로젝트의 stage 게이트를 통과할 수 없도록 하기 위함.
- 프로젝트 접근 권한 존재

---

### Business Rules

실행 시점 기준 아래 정보를 Snapshot 저장

```text id="e13"
api_name
endpoint
is_required_approval
is_update_execution
request_json
```

`is_required_approval`은 관리자가 API의 승인 필요 여부를 이후에 바꾸더라도 과거 실행 이력의 판정(승인 시나리오를 탔는지)이 흔들리지 않도록 실행 시점 값을 그대로 저장한다. `is_update_execution`은 요청의 `is_update` 값을 그대로 스냅샷한 것으로, 실행 이력의 `endpoint` 컬럼에 `api.endpoint`/`api.update_endpoint` 중 어느 쪽이 담겼는지 구분하는 용도다.

실제 호출 URL 조합

```text
project.api_base_url + (is_update=1이면 api.update_endpoint, 아니면 api.endpoint)

예시)
api_base_url = https://game.com/gm-api
endpoint     = /reward/give
호출 URL     = https://game.com/gm-api/reward/give
```

`api_base_url` 은 Snapshot 저장 대상이 아니며 호출 시점의 `project.api_base_url` 을 사용한다.

요청 성공 후로부터 10초 내 응답이 없을 경우 Failure 처리하며 사유는 `Timeout Response` 로 한다.

---

### Response

```json id="e14"
{
  "result": 0,
  "data": {
    "api_execution_id": 1000,
    "...": "생략"
  }
}
```

---

# 5. Get Execution List

## Endpoint

```http id="e15"
GET /api-executions
```

### Query Parameters

| Name                    | Required | Description                                           |
| ----------------------- | -------- | ----------------------------------------------------- |
| project_id              | Y        | SUPER_ADMIN: 전체 가능 / 그 외: 해당 project_id에 실제 활성 user_role이 있어야 조회 가능 |
| api_id                  | N        |                                                       |
| request_user_id         | N        | OPERATOR: 서버가 자동으로 본인 ID 강제 적용 (파라미터 무시)             |
| status                  | N        |                                                       |
| required_approval_only  | N        | 1이면 실행 시점 승인 필요(`is_required_approval=1`) 건만 반환, 생략 시 전체 |
| page                    | Y        |                                                       |
| page_size               | Y        | 20/30/50/100 중 선택. 기본 20                               |

### 권한별 조회 범위

| 역할 | project_id | request_user_id |
| ---- | ---------- | --------------- |
| SUPER_ADMIN (10) | 모든 company의 project 가능 | 모든 파라미터 사용 가능 |
| DEVELOPER (20) / APPROVER (30) | 실제 활성 user_role이 있는 project만 가능 | 모든 파라미터 사용 가능 |
| OPERATOR (40) | 실제 활성 user_role이 있는 project만 가능 | 서버가 본인 ID 자동 강제 적용 |

SUPER_ADMIN 외에는 project_id에 대한 실제 활성 user_role이 없으면 20001을 반환한다(project_id는 호출자가 이미 아는 값이라 존재 자체를 숨기지 않음).

---

### Sorting

```sql id="e18"
ORDER BY requested_at DESC
```

---

# 6. Search Execution

## Endpoint

```http id="e19"
GET /api-executions/{api_execution_id}
```

### Description

실행번호 조회

### Business Rules

- OPERATOR(40) : 본인 요청 건이 아니면 31009(이력 존재 자체를 숨김)
- 그 외(SUPER_ADMIN 제외) : 대상 project_id에 실제 활성 user_role이 없으면 20001

---

### Response

```json id="e20"
{
  "result": 0,
  "data": {
    "api_execution_id": 1000,
    "api_id": 10,
    "api_name": "재화 지급",
    "endpoint": "/reward/give",
    "is_required_approval": 1,
    "request_user_id": 10,
    "request_user_name": "operator1",
    "approve_user_name": "approver1",
    "status": 40,
    "request_json": {
      "...": "생략"
    },
    "response_data": {
      "...": "생략"
    },
    "reject_reason": null,
    "error_message": null,
    "is_result_unknown": 0,
    "retry_count": 0,
    "retry_user_name": null,
    "requested_at": "2026-06-22 10:00:00",
    "approved_at": "2026-06-22 10:01:00",
    "executed_at": "2026-06-22 10:01:01",
    "retried_at": null,
    "is_retryable": 0
  }
}
```

`request_user_id`는 취소 권한 판단(요청자 본인 여부) 용도로만 raw 값을 유지하고, 그 외 사용자 표시는 `request_user_name`/`approve_user_name`/`retry_user_name`을 사용한다(`approve_user_id`는 응답에 포함하지 않음).

`is_result_unknown`/`retry_count`/`retry_user_name`/`retried_at`/`is_retryable`은 상세 조회(및 실행/승인/다시 보내기 응답)에만 포함된다. `is_retryable`은 서버가 §11의 재전송 가능 조건(권한 제외)을 그대로 계산해 반환한 값으로, 화면은 이 값을 그대로 사용해야 한다 — 조건을 클라이언트에서 다시 계산하지 않는다. `idempotency_key`는 어떤 응답에도 노출되지 않는다.

---

# 7. Approval Queue

## Endpoint

```http id="e21"
GET /api-executions/pending
```

### Permission

- SUPER_ADMIN
- DEVELOPER
- APPROVER

### Query Parameters

| Name       | Required | Description        |
| ---------- | -------- | ------------------ |
| project_id | Y        | SUPER_ADMIN 외에는 실제 활성 user_role이 없으면 20001 |
| page       | Y        |                    |
| page_size  | Y        | 20/30/50/100 중 선택. 기본 20 |

### Condition

```sql id="e22"
status = 10
```

### Sorting

```sql id="e24"
ORDER BY requested_at ASC
```

오래 기다린 요청 우선

---

# 8. Approve Execution

## Endpoint

```http id="e25"
POST /api-executions/{api_execution_id}/approve
```

### Permission

- SUPER_ADMIN
- DEVELOPER
- APPROVER

라우트 레벨 역할 검사와 별개로, SUPER_ADMIN 외에는 대상 실행이 속한 프로젝트에 대해 DEVELOPER 또는 APPROVER 활성 `user_role`을 실제로 보유해야 한다(`SP_APPROVE_API_EXECUTION`이 `api_execution→api→project`를 조인해 재검증). 다른 프로젝트에서만 권한을 가진 사용자가 세션의 전역 `role_code`만으로 무관한 프로젝트의 승인대기 건을 처리할 수 없도록 하기 위함 — 미보유 시 31009(이력 존재 자체를 숨김).

### State Transition

```text id="e26"
10 → 20
```

---

### Business Rules

승인 후 즉시 API 실행
단, 요청 성공 후로부터 10초 내 응답이 없을 경우 Failure 처리하며 사유는 `Timeout Response` 로 한다.

---

### Success

```text id="e27"
20 → 40
```

---

### Failure

```text id="e28"
20 → 50
```

---

### approve_user_id

저장

---

### approved_at

저장

---

# 9. Reject Execution

## Endpoint

```http id="e29"
POST /api-executions/{api_execution_id}/reject
```

### Permission

- SUPER_ADMIN
- DEVELOPER
- APPROVER

Approve와 동일하게 SUPER_ADMIN 외에는 대상 프로젝트에 DEVELOPER/APPROVER 활성 `user_role`을 실제로 보유해야 한다(`SP_REJECT_API_EXECUTION` 재검증, 미보유 시 31009).

### State Transition

```text id="e30"
10 → 30
```

---

### Request

```json id="e31"
{
  "reject_reason": "운영 정책 위반"
}
```

---

### Validation

```text id="e32"
reject_reason 필수
```

---

### Business Rules

approve_user_id 저장

반려자 저장

---

# 10. Cancel Execution

## Endpoint

```http id="e33"
POST /api-executions/{api_execution_id}/cancel
```

### Permission

요청자 본인

---

### State Transition

```text id="e34"
10 → 60
```

---

### Validation

승인 전 상태만 가능

```text id="e35"
status = 10
```

---

### Request

```json id="e36"
{
  "reject_reason": "사용자 요청 취소"
}
```

`reject_reason` 은 반려(REJECTED) 와 취소(CANCELED) 공용 컬럼이며, 취소 사유도 동일 필드에 저장한다.

---

### Validation

```text id="e37"
reject_reason 필수
```

---

# 11. Retry Execution

## Endpoint

```http id="e36b"
POST /api-executions/{api_execution_id}/retry
```

### Permission

- SUPER_ADMIN
- DEVELOPER
- APPROVER
- OPERATOR (본인이 요청한 건만)

세션 `role_code`가 아니라 대상 프로젝트의 실제 활성 `user_role`로 판정한다(§4 Validation과 동일한 재검증 패턴). OPERATOR는 본인 요청 건이 아니면 거부된다.

### Request

요청 본문을 받지 않는다 — 저장된 `request_json`을 한 글자도 바꾸지 않고 그대로 재호출하므로 내용을 바꿀 수 없다.

### State Transition

```text id="e36c"
50 → 20
```

재승인을 요구하지 않는다 — 이미 승인됐던 내용을 그대로(같은 `idempotency_key`로) 재전송하는 것이므로, `approve_user_id`는 원래 승인자 값을 그대로 유지한다.

### Validation (재전송 가능 조건)

| 조건 | 설명 |
| ---- | ---- |
| `status = 50` | FAILED 상태만 |
| `is_result_unknown = 1` | 결과를 확정할 수 없는 실패만 (§12) |
| `idempotency_key IS NOT NULL` | 멱등 키가 있어야 함 |
| `is_update_execution = 0` | 편집 그리드 저장(§4 `is_update=1`) 건은 제외 — 전체 교체라 늦게 다시 보내면 그 사이 다른 사람이 저장한 내용을 예전 값으로 덮어쓴다 |
| `COALESCE(approved_at, requested_at)` 기준 7일 이내 | 오래된 건은 재전송하지 않음 |
| `api.status = 1` | 대상 API가 활성 상태 |
| api_stage 역할 접근 | §4 Validation과 동일 규칙 (대상 프로젝트 실제 권한 기준) |

위 조건을 전부 만족하는지는 서버가 상세 조회 응답의 `is_retryable`로 미리 계산해 반환한다(권한 조건은 제외, 화면은 이 값을 그대로 사용).

### Failure

| 상황 | result |
| ---- | ------ |
| 이력 없음 / 위 표의 재전송 조건 미충족(PENDING·편집 그리드 저장·확실한 실패·키 없음·7일 초과) / 권한 없음(OPERATOR 타인 건 포함) | 31009 (존재 자체를 숨김, §8/§9와 동일 정책) |
| API 비활성 | 30003 |
| api_stage 위반 | 20001 |

### Business Rules

재전송 즉시 저장된 `endpoint`/`request_json`/`idempotency_key`로 다시 HTTP 호출한다. 원 요청자(`request_user_id`)를 `X-GM-Operator-Id`로, 원 승인자(있으면)를 `X-GM-Approver-Id`로 그대로 보낸다 — 다시 보낸 사용자(`retry_user_id`)는 이 두 헤더에 등장하지 않고 `retry_count`/`retry_user_name`/`retried_at`으로만 기록된다.

재호출 결과는 §12와 동일하게 처리된다 — 다시 보낸 호출이 실패하면 그 실패의 종류와 무관하게 `is_result_unknown=1`을 유지한다(첫 시도가 실제로 처리됐는지 여전히 알 수 없기 때문). 성공해야만 `is_result_unknown=0`으로 바뀐다.

### Response

```json id="e36d"
{
  "result": 0,
  "data": {
    "api_execution_id": 1000,
    "...": "생략"
  }
}
```

### 한계

- 대상 게임 서버가 `X-GM-Idempotency-Key`를 지원하지 않으면 중복 처리를 막지 못한다.
- HTTP 호출 도중 GM 서버 자체가 꺼져 실행 이력이 `PENDING(10)`/`APPROVED(20)`에 멈춘 경우는 이 기능으로 다시 보낼 수 없다(§16 참고) — `status=50`으로 종결된 건만 대상이다.
- 첫 실행 이후 `project.api_base_url`을 다른 서버로 바꾸면, 그 새 서버는 같은 `idempotency_key`를 알지 못한다.

---

# 12. Execution Result

## Success

### State

```text id="e38"
40
```

### Save

```text id="e39"
response_data
executed_at
```

---

## Failure

### State

```text id="e40"
50
```

### Save

```text id="e41"
error_message
executed_at
is_result_unknown
```

### is_result_unknown 판정 (메시지 문자열이 아니라 오류 종류로 판단)

| 값 | 의미 | 해당 상황 |
| -- | ---- | --------- |
| 0 | 확실한 실패(또는 성공) | 외부 호출 전 서버 내부 오류(멱등 키·`project_id` 누락, `api_key` 복호화 실패 등), 4xx 응답, HTTP 200인데 `result != 0` |
| 1 | 결과 모름 | 타임아웃, 연결 실패 등 응답 자체가 없음, 5xx 응답, 성공 응답을 받았지만 GM이 그 결과 저장에 실패함 |

§11 다시 보내기로 호출된 경우는 이번 시도의 실패 종류와 무관하게 항상 1을 유지한다 — 첫 시도가 실제로 처리됐는지 여전히 알 수 없기 때문이다. 성공하면(재전송 여부와 무관하게) 0으로 바뀐다. `is_result_unknown=1`인 건만 §11로 다시 보낼 수 있다.

---

# 13. Visibility Rules

## SUPER_ADMIN

모든 실행 이력 조회 가능

---

## 일반 사용자

본인이 실제 활성 `user_role`을 가진 프로젝트만 조회 가능 (같은 회사 소속이어도 role 미배정 프로젝트는 제외 — company 단위가 아닌 project 단위 스코핑)

---

## OPERATOR

본인이 요청한 건만 조회 가능

서버가 토큰의 user_id 를 기준으로 request_user_id 를 자동 강제 적용하며, 클라이언트가 전달한 request_user_id 파라미터는 무시한다.

---

## APPROVER

위 "일반 사용자" 규칙과 동일 — 본인이 실제 활성 `user_role`을 가진(승인 대상) 프로젝트의 모든 실행 이력 조회 가능

---

# 14. request_json Rule

request_json 은 반드시 저장한다.

실제 API 호출 원문 그대로 저장한다.

파라미터가 없는 API 의 경우에도 빈 오브젝트로 전송하며 DB 에 `{}` 로 저장한다.

```text
파라미터 없는 API 요청 예시
{ "request_json": {} }
```

파라미터가 있는 API 요청 예시

```json id="e42"
{
  "user_id": 10001,
  "item_id": 20001,
  "count": 10
}
```

---

# 15. response_data Rule

response_data 는 실제 API 응답 원문 저장

응답 포맷은 고정

```json id="e43"
{
  "result": 0,
  "data": ["... 생략 ..."]
}
```

---

# 16. Important Business Rules

### 실행 가능 조건

```text
api.status = 1
```

api_stage 별 실행 가능 역할

| api_stage | 실행 가능 역할                             |
| --------- | ------------------------------------------ |
| 20 (개발) | SUPER_ADMIN, DEVELOPER                     |
| 30 (승인) | SUPER_ADMIN, DEVELOPER, APPROVER           |
| 40 (운영) | SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR |

이 표의 역할 판정은 대상 프로젝트에 대한 실제 `user_role` 기준이다(§4 Validation 참고, SUPER_ADMIN 제외).

---

### request_json

필수 저장

---

### 물리 삭제

지원하지 않음

---

### 승인자

approve_user_id 컬럼 사용

승인자 / 반려자 공통 저장

---

### 반려

reject_reason 필수

---

### 취소

reject_reason 필수

요청자 본인만 가능

---

### 다시 보내기(§11)의 한계

- `X-GM-Idempotency-Key`를 지원하지 않는 게임 서버는 중복 처리를 막지 못한다.
- HTTP 호출 도중 GM 서버가 꺼져 `PENDING(10)`/`APPROVED(20)`에 멈춘 실행은 다시 보내기로 처리할 수 없다 — `status=50`으로 종결된 건만 대상이다.
- 첫 실행 이후 `project.api_base_url`을 다른 서버로 바꾸면 그 서버는 같은 `idempotency_key`를 모른다.
