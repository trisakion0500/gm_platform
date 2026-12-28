# 15_SCREEN_LIST.md

# 화면 목록 (Screen List)

GM-Tool 프론트엔드 화면 목록 및 역할별 접근 권한 정의.

역할 정의 및 메뉴별 접근 권한 상세는 `14_MENU_PERMISSION.md` 참고.

---

# 1. 전체 화면 목록

| ID      | 화면명              | Route                           | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR | 비고                                                    |
| ------- | ------------------- | ------------------------------- | :---------: | :-------: | :------: | :------: | ------------------------------------------------------- |
| **인증** |
| SCR-001 | 로그인              | `/login`                        | O           | O         | O        | O        | 미인증 전용                                             |
| SCR-002 | 회원가입            | `/signup`                       | O           | O         | O        | O        | 미인증 전용                                             |
| **관리 메뉴** |
| SCR-010 | 회사 목록           | `/admin/companies`                    | O           | O         | -        | -        | DEVELOPER: 본인 회사만                                  |
| SCR-011 | 회사 등록           | `/admin/companies/new`                | O           | -         | -        | -        |                                                         |
| SCR-012 | 회사 상세·수정      | `/admin/companies/:company_id`        | O           | O         | -        | -        | 수정: SUPER_ADMIN만                                     |
| SCR-020 | 프로젝트 목록       | `/admin/projects`                     | O           | O         | -        | -        | DEVELOPER: 실제 DEVELOPER 역할보유 프로젝트만            |
| SCR-021 | 프로젝트 등록       | `/admin/projects/new`                 | O           | -         | -        | -        |                                                         |
| SCR-022 | 프로젝트 상세·수정  | `/admin/projects/:project_id`         | O           | O         | -        | -        | 조회·수정 모두 DEVELOPER는 실제 DEVELOPER 역할보유 프로젝트만; 수정 범위: SUPER_ADMIN(전체), DEVELOPER(API Base URL/API 키만) |
| SCR-030 | 사용자 목록         | `/admin/users`                        | O           | O         | -        | -        | 상태 콤보박스(전체/승인대기/정상/반려/사용중지) 필터; DEVELOPER: 본인 소속 회사 전체 status |
| SCR-031 | 사용자 상세·수정    | `/admin/users/:user_id`               | O           | O         | -        | -        | 수정·승인·반려·사용중지/재개·비밀번호초기화·권한관리: SUPER_ADMIN만                  |
| SCR-040 | 감사 로그 목록      | `/admin/audit-logs`                   | O           | O         | O        | -        | SUPER_ADMIN 외: 프로젝트 로그는 실제 배정만, company·user 로그는 자사만 |
| SCR-041 | 감사 로그 상세      | `/admin/audit-logs/:log_audit_id`     | O           | O         | O        | -        |                                                         |
| SCR-042 | 감사 로그 검색      | `/admin/audit-logs/search`            | O           | O         | O        | -        | 자연어 검색(rag_server). 헤더 회사/프로젝트로 검색 범위 좁히기 가능(선택), `RAG_ENABLED`/`VITE_RAG_ENABLED` 둘 다 true일 때만 노출 |
| SCR-130 | 코드그룹·코드아이템 | `/admin/code-groups`            | O           | O         | -        | -        | 헤더 프로젝트 선택 필요. 엑셀형 그리드 한 페이지에서 조회·등록·수정(등록/상세 화면 분리 없음). APPROVER/OPERATOR는 이 화면 접근 불가 — `GET /code-groups/active-with-items`로 API 화면에서 코드값만 참조 |
| SCR-140 | API 목록(관리)      | `/admin/apis`                   | O           | O         | -        | -        | 헤더 프로젝트 선택 필요, api_stage/상태 필터                |
| SCR-141 | API 등록(관리)      | `/admin/apis/new`               | O           | O         | -        | -        |                                                         |
| SCR-142 | API 상세·수정(관리) | `/admin/apis/:api_id`           | O           | O         | -        | -        | Request/Response 파라미터 등록·수정 포함(Tabs: 기본정보/Request/Response) |
| **비관리 메뉴** |
| SCR-100 | API (실행 워크스페이스) | `/apis`                     | O           | O         | O        | O        | List/New/Detail 패턴 아님 — 사이드바에서 API를 체크박스로 다중 선택하면 선택 순서대로 우측에 실행 패널(Request 입력폼+Response 결과)이 열림. project_id 선택 필요 |
| SCR-110 | API 실행 이력 목록  | `/executions`                   | O           | O         | O        | O        | OPERATOR: 본인 건만; project_id 선택 필요               |
| SCR-111 | API 실행 이력 상세  | `/executions/:api_execution_id` | O           | O         | O        | O        |                                                         |
| SCR-120 | 승인 대기 목록      | `/executions/pending`           | O           | O         | O        | -        | project_id 선택 필요, 조회 전용(승인/반려 버튼 없음)     |
| SCR-121 | 승인 대기 상세      | `/executions/pending/:api_execution_id` | O   | O         | O        | -        | 승인/반려는 이 화면에서만 처리(파라미터 확인 없이 처리 못 하도록 목록에서 액션 제거) |
| SCR-150 | 문서 검색           | `/doc-search`                   | O           | O         | O        | O        | `RAG_ENABLED`/`VITE_RAG_ENABLED`가 둘 다 true일 때만 메뉴 노출·라우트 등록(`21_RAG_SERVER.md` 참고) |
| SCR-151 | API 검색            | `/api-search`                   | O           | O         | O        | O        | 자연어 검색(rag_server). 헤더 선택 프로젝트로 강제 스코핑(SUPER_ADMIN 예외 없음), project_id 미선택 시 검색 UI 대신 안내 문구. `RAG_ENABLED`/`VITE_RAG_ENABLED` 둘 다 true일 때만 노출 |
| **내 계정** |
| SCR-200 | 내 계정             | `/my-account`                   | O           | O         | O        | O        | 내 정보 조회 + 비밀번호 변경 + 로그아웃                 |

---

# 2. 화면 상세

## 2.1 인증

### SCR-001. 로그인

- **Route:** `/login`
- **접근:** 미인증 사용자 (로그인 후 자동 리다이렉트)
- **주요 기능:** 로그인 ID / 비밀번호 입력, 상태별 오류 메시지 표시 (승인 대기 / 반려 / 사용 중지)
- **연관 API:**

  | Method | Endpoint      | 설명                       |
  | ------ | ------------- | -------------------------- |
  | POST   | /auth/login   | 로그인 및 토큰 발급        |
  | POST   | /auth/refresh | Access Token 재발급 (자동) |

---

### SCR-002. 회원가입

- **Route:** `/signup`
- **접근:** 미인증 사용자
- **주요 기능:** 회사코드 / 프로젝트코드(선택) 직접 입력("담당자에게 문의하여 코드를 받아 입력하세요" 안내), 로그인 ID / 이름 / 이메일 / 휴대폰번호 / 부서(선택) / 직급(선택) / 비밀번호 입력, 가입 후 승인 대기 안내. 회사/프로젝트 목록 드롭다운이 아니라 코드 텍스트 입력인 이유는 `GET /companies`/`GET /projects`가 인증 필수라 로그인 전 화면에서 못 쓰기 때문(`17_FRONTEND_BUILD_PLAN.md` Stage 6 참고). 코드 검증은 입력 중이 아닌 제출 시점에만 수행.
- **연관 API:**

  | Method | Endpoint            | 설명                                             |
  | ------ | ------------------- | ------------------------------------------------ |
  | GET    | /companies/lookup   | 회사코드로 활성 회사 조회 (인증 불필요)          |
  | GET    | /projects/lookup    | 프로젝트코드로 활성 프로젝트 조회 (인증 불필요)  |
  | POST   | /auth/signup        | 회원가입                                         |

---

## 2.2 관리 메뉴

### SCR-010. 회사 목록

- **Route:** `/admin/companies`
- **접근:** SUPER_ADMIN, DEVELOPER (DEVELOPER: 본인 회사만)
- **주요 기능:** 회사 목록 조회 (상태 필터, 페이지네이션), 등록 버튼 (SUPER_ADMIN), 상세 이동
- **연관 API:**

  | Method | Endpoint   | 설명      |
  | ------ | ---------- | --------- |
  | GET    | /companies | 회사 목록 |

---

### SCR-011. 회사 등록

- **Route:** `/admin/companies/new`
- **접근:** SUPER_ADMIN
- **주요 기능:** 회사 코드 / 이름 / 설명 입력 및 등록
- **연관 API:**

  | Method | Endpoint   | 설명      |
  | ------ | ---------- | --------- |
  | POST   | /companies | 회사 등록 |

---

### SCR-012. 회사 상세·수정

- **Route:** `/admin/companies/:company_id`
- **접근:** SUPER_ADMIN (수정), DEVELOPER (조회만)
- **주요 기능:** 회사 정보 조회, 코드 / 이름 / 설명 / 상태 수정 (SUPER_ADMIN)
- **연관 API:**

  | Method | Endpoint                | 설명      |
  | ------ | ----------------------- | --------- |
  | GET    | /companies/{company_id} | 회사 상세 |
  | PATCH  | /companies/{company_id} | 회사 수정 |

---

### SCR-020. 프로젝트 목록

- **Route:** `/admin/projects`
- **접근:** SUPER_ADMIN, DEVELOPER (DEVELOPER: 본인이 실제 DEVELOPER 역할로 배정된 프로젝트만)
- **주요 기능:** 프로젝트 목록 조회. 회사 필터는 화면 자체가 아닌 헤더의 전역 회사 선택 콤보박스를 그대로 사용(SUPER_ADMIN만 "전체 회사" 선택 가능, 그 외 역할은 본인 소속 회사로 고정), 화면에는 상태 필터·페이지네이션만 존재. 등록 버튼 (SUPER_ADMIN), 상세 이동
- **연관 API:**

  | Method | Endpoint  | 설명          |
  | ------ | --------- | ------------- |
  | GET    | /projects | 프로젝트 목록 |

---

### SCR-021. 프로젝트 등록

- **Route:** `/admin/projects/new`
- **접근:** SUPER_ADMIN
- **주요 기능:** 회사 선택, 프로젝트 코드 / 이름 / API Base URL / 설명 입력 및 등록
- **연관 API:**

  | Method | Endpoint   | 설명               |
  | ------ | ---------- | ------------------ |
  | GET    | /companies | 회사 선택 목록     |
  | POST   | /projects  | 프로젝트 등록      |

---

### SCR-022. 프로젝트 상세·수정

- **Route:** `/admin/projects/:project_id`
- **접근:** SUPER_ADMIN (전체 수정), DEVELOPER (조회 + API Base URL/API 키만 수정, 본인이 실제 DEVELOPER 역할로 배정된 프로젝트에 한함)
- **주요 기능:** 프로젝트 정보 조회, 코드 / 이름 / 설명 / 상태 수정 (SUPER_ADMIN), API Base URL 수정 (SUPER_ADMIN, DEVELOPER), X-API-Key 발급/재발급 (SUPER_ADMIN, DEVELOPER — 발급 응답에만 평문이 1회 노출되는 모달, 이후 조회는 발급 여부(Tag)만 표시). API Base URL 변경 시 발급된 키가 자동 폐기되면 "재발급 필요" 경고 배너 노출
- **연관 API:**

  | Method | Endpoint                          | 설명                        |
  | ------ | ---------------------------------- | --------------------------- |
  | GET    | /projects/{project_id}            | 프로젝트 상세               |
  | PATCH  | /projects/{project_id}            | 프로젝트 수정 (SUPER_ADMIN) |
  | PATCH  | /projects/{project_id}/connection | API Base URL 수정 (SUPER_ADMIN, DEVELOPER) |
  | POST   | /projects/{project_id}/api-key    | X-API-Key 발급/재발급 (SUPER_ADMIN, DEVELOPER) |

---

### SCR-030. 사용자 목록

- **Route:** `/admin/users`
- **접근:** SUPER_ADMIN, DEVELOPER (DEVELOPER: 본인 소속 회사 전체 status 조회 가능)
- **주요 기능:** 사용자 목록 조회. 회사 필터는 화면 자체가 아닌 헤더의 전역 회사 선택 콤보박스를 그대로 사용(SUPER_ADMIN만 "전체 회사" 선택 가능, 그 외 역할은 본인 소속 회사로 고정), 화면에는 상태 콤보박스(전체/승인대기/정상/반려/사용중지) 필터·페이지네이션만 존재, 상세 이동
- **연관 API:**

  | Method | Endpoint | 설명                                      |
  | ------ | -------- | ----------------------------------------- |
  | GET    | /users   | 사용자 목록 (company_id·status 파라미터로 필터링) |

---

### SCR-031. 사용자 상세·수정

- **Route:** `/admin/users/:user_id`
- **접근:** SUPER_ADMIN (수정·승인·반려·권한관리), DEVELOPER (조회만)
- **주요 기능:** 사용자 정보 조회, 이름 / 이메일 / 휴대폰번호 / 부서 / 직급 / 상태 수정, 가입 승인 / 반려, 비밀번호 강제 초기화, User Role 등록·수정 (모두 SUPER_ADMIN만)
- **연관 API:**

  | Method | Endpoint                           | 설명                 |
  | ------ | ---------------------------------- | -------------------- |
  | GET    | /users/{user_id}                   | 사용자 상세          |
  | PATCH  | /users/{user_id}                   | 사용자 수정          |
  | POST   | /users/{user_id}/approve           | 가입 승인            |
  | POST   | /users/{user_id}/reject            | 가입 반려            |
  | POST   | /users/{user_id}/reset-password    | 비밀번호 강제 초기화 |
  | GET    | /user-roles                        | 권한 목록            |
  | POST   | /user-roles                        | 권한 등록            |
  | PATCH  | /user-roles/{user_id}/{project_id} | 권한 수정            |

---

### SCR-040. 감사 로그 목록

- **Route:** `/admin/audit-logs`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER (SUPER_ADMIN 외: 프로젝트 로그는 대상 프로젝트에 role_code≤30으로 실제 배정만 되어 있으면 세션 role_code와 무관하게 조회 가능, company·user 로그는 자사만)
- **주요 기능:** 감사 로그 목록 조회. 회사·프로젝트 필터는 화면 자체가 아닌 헤더의 전역 회사/프로젝트 선택을 그대로 사용(SUPER_ADMIN만 "전체" 선택 가능), 화면에는 테이블 / 작업 유형 / 기간 필터·페이지네이션 존재(작업자 필터는 없음 — 대신 목록·상세 모두 프로젝트/작업자를 원시 ID가 아닌 이름으로 표시), 상세 이동
- **연관 API:**

  | Method | Endpoint    | 설명           |
  | ------ | ----------- | -------------- |
  | GET    | /log-audits | 감사 로그 목록 |

---

### SCR-041. 감사 로그 상세

- **Route:** `/admin/audit-logs/:log_audit_id`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER
- **주요 기능:** before_json / after_json 비교 조회, 작업 유형 (CREATE / UPDATE / STATUS_CHANGE) 확인
- **연관 API:**

  | Method | Endpoint                   | 설명           |
  | ------ | -------------------------- | -------------- |
  | GET    | /log-audits/{log_audit_id} | 감사 로그 상세 |

---

### SCR-042. 감사 로그 검색

- **Route:** `/admin/audit-logs/search`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER (`GET /log-audits`와 동일 범위 — OPERATOR 접근 불가)
- **주요 기능:** 질의어 입력 → 감사 로그를 의미 기반으로 검색해 결과 카드(테이블/작업유형/작업자/일시/diff 요약 문장)로 표시. 카드 클릭이 아니라 "더보기"로 인라인 확장(상세 페이지 이동 없음). 헤더의 회사/프로젝트 선택으로 검색 범위를 좁힐 수 있다(선택 — project_id가 있으면 company_id는 무시, 둘 다 없으면 호출자의 전체 권한 범위로 검색). narrow 조건은 항상 호출자 권한 범위와의 교집합으로만 작용해 권한 밖 데이터를 노출하지 않는다.
- **노출 조건:** 서버 `RAG_ENABLED`와 클라이언트 `VITE_RAG_ENABLED`가 둘 다 `true`일 때만 노출·등록된다(SCR-150과 동일 원칙).
- **연관 API:**

  | Method | Endpoint          | 설명                          |
  | ------ | ----------------- | ----------------------------- |
  | GET    | /log-audit-search | 감사 로그 검색(rag_server 프록시) |

---

### SCR-130. 코드그룹·코드아이템

- **Route:** `/admin/code-groups`
- **접근:** SUPER_ADMIN, DEVELOPER (APPROVER/OPERATOR는 이 화면에 접근 불가 — 관리 라우트 가드가 회사/프로젝트/사용자와 동일하게 SUPER_ADMIN/DEVELOPER로 제한)
- **주요 기능:** 등록/상세 화면을 따로 두지 않고 **엑셀형 편집 그리드 한 페이지**에서 코드그룹 조회·등록·수정을 모두 처리. 프로젝트는 화면 자체 선택 없이 헤더의 전역 프로젝트 선택을 그대로 사용(미선택 시 안내 문구만 표시). "코드그룹 추가" 버튼으로 그룹ID 없는 신규 행을 그리드에 추가하고, 셀을 직접 편집한 뒤 "적용" 버튼을 눌러야 실제로 저장(신규 행은 POST, 변경된 기존 행은 PATCH)됨 — 셀 변경마다 즉시 저장하지 않음. 그룹ID는 auto_increment라 화면에 노출하지 않고, 신규 행은 코드그룹코드도 함께 입력하지만 저장 후에는 코드값이 수정 불가능해짐(서버 규칙과 동일)
- **코드 아이템**: 코드그룹 행을 확장(expand)하면 하단에 동일한 엑셀형 그리드로 해당 그룹의 코드 아이템을 관리(추가/수정/적용 동일 패턴). 그룹이 아직 저장되지 않은 신규 행이면 확장 불가(그룹ID가 있어야 아이템 등록 가능)
- **저장 실패 처리**: "적용" 시 일부 행만 실패해도 성공한 행은 반영하고 실패한 행만 에러 메시지와 함께 편집 상태로 남겨 재시도 가능(행 배경색으로 강조)
- **APPROVER/OPERATOR의 코드값 참조**: 이 화면에는 접근할 수 없지만, `GET /code-groups/active-with-items?project_id=`(전 역할 허용, 프로젝트의 활성 코드그룹+활성 아이템을 한 번에 반환)를 통해 API 상세/실행 화면(Stage 5 후반)에서 SELECT/RADIO/CHECKBOX 값을 조회한다. N+1 방지를 위해 그룹별 `active-items` 개별 호출 대신 프로젝트 단위로 한 번에 내려주는 전용 엔드포인트다.
- **연관 API:**

  | Method | Endpoint                              | 설명                                          |
  | ------ | -------------------------------------- | --------------------------------------------- |
  | GET    | /code-groups?project_id={id}          | 코드 그룹 목록 (project_id 필수)             |
  | POST   | /code-groups                          | 코드 그룹 등록                               |
  | PATCH  | /code-groups/{code_group_id}          | 코드 그룹 수정                               |
  | GET    | /code-items?code_group_id={id}        | 코드 아이템 목록 (code_group_id 필수)        |
  | POST   | /code-items                           | 코드 아이템 등록                             |
  | PATCH  | /code-items/{code_item_id}            | 코드 아이템 수정                             |
  | GET    | /code-groups/active-with-items?project_id={id} | 프로젝트의 활성 코드그룹+아이템 일괄 조회 (전 역할) |

---

### SCR-140. API 목록(관리)

- **Route:** `/admin/apis`
- **접근:** SUPER_ADMIN, DEVELOPER
- **주요 기능:** 헤더 프로젝트 선택 사용(화면 자체 선택 없음), API 목록 조회(api_stage / 상태 필터, 페이지네이션), 등록 버튼, 상세 이동
- **연관 API:**

  | Method | Endpoint  | 설명                       |
  | ------ | --------- | -------------------------- |
  | GET    | /apis     | API 목록 (project_id 필수) |

---

### SCR-141. API 등록(관리)

- **Route:** `/admin/apis/new`
- **접근:** SUPER_ADMIN, DEVELOPER
- **주요 기능:** 프로젝트 선택, API 코드 / 이름 / 엔드포인트 / 설명 / 승인 필요 여부 / 응답 뷰 타입 / 표시 순서 입력
- **연관 API:**

  | Method | Endpoint  | 설명               |
  | ------ | --------- | ------------------ |
  | GET    | /projects | 프로젝트 선택 목록 |
  | POST   | /apis     | API 등록           |

---

### SCR-142. API 상세·수정(관리)

- **Route:** `/admin/apis/:api_id`
- **접근:** SUPER_ADMIN, DEVELOPER
- **주요 기능:** Tabs(기본정보/Request/Response) 구성. 기본정보 조회·수정, Request/Response 파라미터 등록·수정
- **비고:** 핵심 필드(`api_code`/`endpoint`/`is_required_approval`/`response_view_type`/`update_endpoint`) 수정 시 api_stage 자동 개발(20) 롤백. `response_view_type=3`(EDITABLE_GRID) 선택 시 `update_endpoint`(편집 그리드 저장 시 호출할 Endpoint) 입력 필드가 노출되며 필수 입력
- **연관 API:**

  | Method | Endpoint                         | 설명                                |
  | ------ | --------------------------------- | ----------------------------------- |
  | GET    | /apis/{api_id}                   | API 상세 (requests, responses 포함) |
  | PATCH  | /apis/{api_id}                   | API 수정                            |
  | POST   | /apis/{api_id}/requests          | Request 파라미터 등록               |
  | PATCH  | /api-requests/{api_request_id}   | Request 파라미터 수정               |
  | POST   | /apis/{api_id}/responses         | Response 파라미터 등록              |
  | PATCH  | /api-responses/{api_response_id} | Response 파라미터 수정              |

---

## 2.3 비관리 메뉴

### SCR-100. API (실행 워크스페이스)

- **Route:** `/apis`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR
- **List/New/Detail 3분할 패턴이 아닌 예외 화면** — 코드그룹(SCR-130)과 마찬가지로 등록·상세를 분리하지 않고, 좌측 사이드바 "API" 메뉴를 펼치면 현재 선택된 프로젝트의 활성 API가 체크박스 목록으로 나타난다(`api_stage`별 실행 가능 역할에 안 맞는 API는 목록에서 아예 숨김 — `14_MENU_PERMISSION.md` §3.2 기준). 체크하면 우측 작업영역에 해당 API 패널이 선택한 순서대로 열리고, 해제(체크 해제 또는 패널의 X 버튼)하면 닫힌다 — 좌측 체크박스와 우측 패널 상태는 항상 동기화.
- **패널 구성**: API Name(승인 필요 API면 OPERATOR에게만 "승인필요" 태그 표시) → Request(파라미터별 `component_type` 입력 컨트롤 + 실행 버튼) → Response(실행 전엔 필드 정의만, 실행 후엔 `response_view_type`에 따라 KEY_VALUE/GRID/EDITABLE_GRID로 실제 결과 표시, GRID는 20행 초과 시 스크롤). EDITABLE_GRID(3)는 GRID와 동일하게 표시하되 각 셀이 편집 가능하고 하단에 "저장" 버튼이 있다 — 클릭 시 전체 행(`{ data: [...전체 행] }` 고정 계약)을 `update_endpoint`로 실행 요청(`is_update=1`)한다. 이 저장 실행도 일반 실행과 동일하게 `api_stage`/역할 제한과 승인 파이프라인(`is_required_approval`)을 그대로 따른다. EDITABLE_GRID(3)는 Request 섹션 자체를 표시하지 않는다(정의된 파라미터가 있어도 무시, 빈 안내 문구도 생략) — 실행 버튼만으로 전체 데이터를 불러온다. 그리드에는 "행 추가" 버튼과 행별 삭제 버튼이 있어, 저장 시 전송되는 전체 배열(`{ data: [...전체 행] }`)에 추가·삭제가 그대로 반영된다. 그리드 상단에는 현재 값을 `.xlsx`로 내려받는 "엑셀 다운로드" 버튼도 있다(`xlsx` 패키지, 편집 중인 값 기준).
- **응답 처리**: 외부 API는 모두 `{ result, message, data: [...] }` 봉투로 응답 — `data`는 항상 배열이며 KEY_VALUE는 `data[0]`, GRID는 `data` 전체를 사용. `result`가 0이 아니면(HTTP 200이어도) 실행이력을 FAILED로 처리하고 `message`를 오류로 표시. FAILED이면서 `is_result_unknown=1`(타임아웃·무응답·5xx 등으로 결과 모름)이면 "결과를 확인하지 못했습니다" 경고로 바뀌고, `is_retryable=1`이면 확인 다이얼로그를 거쳐 같은 멱등 키로 다시 보내는 버튼이 함께 뜬다(`POST /api-executions/{id}/retry`). EDITABLE_GRID 저장(`is_update=1`) 호출이 같은 상태면 버튼 대신 "다시 조회해 저장됐는지 확인하세요" 안내만 표시(§11 조건상 편집 그리드 저장은 다시 보내기 대상에서 제외).
- **상태 유지**: 열린 패널·입력값·실행결과는 zustand 스토어(`apiWorkspaceStore`)에 보관되어 다른 메뉴로 이동했다 돌아와도 유지되고, 로그아웃 또는 프로젝트 변경 시 초기화됨.
- **연관 API:**

  | Method | Endpoint                                       | 설명                                          |
  | ------ | ----------------------------------------------- | --------------------------------------------- |
  | GET    | /apis                                           | 프로젝트의 활성 API 목록 (project_id 필수)   |
  | GET    | /apis/{api_id}                                  | API 상세 (requests, responses 포함)          |
  | GET    | /code-groups/active-with-items?project_id={id} | SELECT/RADIO/CHECKBOX 옵션 + 응답 코드 치환용 |
  | POST   | /apis/{api_id}/execute                          | API 실행 (api_stage/역할 기준 제한)          |

---

### SCR-110. API 실행 이력 목록

- **Route:** `/executions`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR (OPERATOR: 본인 건만)
- **주요 기능:** 프로젝트 선택, 실행 이력 목록 조회 (API / 상태 / 요청자 / 승인 필요 건만 필터, 페이지네이션), 상세 이동, 취소 버튼 (요청자 본인·PENDING 상태만)
- **연관 API:**

  | Method | Endpoint                    | 설명                                  |
  | ------ | --------------------------- | ------------------------------------- |
  | GET    | /api-executions             | 실행 이력 목록 (project_id 필수)      |
  | POST   | /api-executions/{id}/cancel | 실행 취소                             |

---

### SCR-111. API 실행 이력 상세

- **Route:** `/executions/:api_execution_id`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR
- **주요 기능:** 실행 정보 (API명 / 엔드포인트 / 요청 파라미터 / 응답 데이터 / 상태 / 승인자 / 반려 사유 / 일시) 조회. FAILED + `is_result_unknown=1` 건은 "결과를 확인하지 못했습니다" 경고와 함께, 서버가 계산한 `is_retryable=1`일 때만 "같은 요청 다시 보내기" 버튼 노출(확인 다이얼로그 거쳐 실행)
- **연관 API:**

  | Method | Endpoint                           | 설명                  |
  | ------ | ---------------------------------- | --------------------- |
  | GET    | /api-executions/{api_execution_id} | 실행 이력 상세        |
  | POST   | /api-executions/{id}/retry         | 같은 요청 다시 보내기 |

---

### SCR-120. 승인 대기 목록

- **Route:** `/executions/pending`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER
- **주요 기능:** 프로젝트 선택, PENDING 실행 목록 조회 (요청 오래된 순), 행 클릭 시 SCR-121로 이동. 조회 전용 — 승인/반려는 상세 화면에서만 처리(요청 파라미터를 보지 않고 승인/반려할 수 없도록 의도적으로 목록 액션 제거)
- **연관 API:**

  | Method | Endpoint                       | 설명                             |
  | ------ | ------------------------------ | -------------------------------- |
  | GET    | /api-executions/pending        | 승인 대기 목록 (project_id 필수) |

---

### SCR-121. 승인 대기 상세

- **Route:** `/executions/pending/:api_execution_id`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER
- **주요 기능:** 실행 정보 조회(SCR-111과 동일 구성) + 승인 / 반려 처리. "목록으로"는 SCR-120(`/executions/pending`)으로 복귀 — SCR-111(`/executions/:id`)과 별도 화면으로 둔 이유는 SCR-111의 "목록으로"가 실행이력 목록(`/executions`)으로 가버려 승인대기 목록으로 못 돌아오는 문제 때문
- **연관 API:**

  | Method | Endpoint                           | 설명           |
  | ------ | ----------------------------------- | -------------- |
  | GET    | /api-executions/{api_execution_id}  | 실행 이력 상세 |
  | POST   | /api-executions/{id}/approve        | 실행 승인      |
  | POST   | /api-executions/{id}/reject         | 실행 반려      |

---

### SCR-150. 문서 검색

- **Route:** `/doc-search`
- **접근:** 전 역할 (SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR)
- **주요 기능:** 질의어 입력 → 설계 문서(`docs/*.md`, `README.md`) 검색 결과 목록(파일명/헤딩/본문 스니펫/유사도) 표시
- **노출 조건:** 서버 `RAG_ENABLED`와 클라이언트 `VITE_RAG_ENABLED`가 둘 다 `true`일 때만 사이드바 메뉴에 노출되고 라우트가 등록된다 — 하나라도 `false`면 메뉴 항목이 빠지고, 직접 URL로 진입해도 404(`NotFoundPage`)로 처리된다. 두 값은 각자 서버·클라이언트 빌드타임에 독립적으로 읽히므로 반드시 같은 값으로 맞춰야 한다(`21_RAG_SERVER.md` 참고).
- **연관 API:**

  | Method | Endpoint      | 설명                  |
  | ------ | ------------- | --------------------- |
  | GET    | /doc-search   | 문서 검색(rag_server 프록시) |

---

### SCR-151. API 검색

- **Route:** `/api-search`
- **접근:** 전 역할 (SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR)
- **주요 기능:** 질의어 입력 → 헤더에서 선택된 프로젝트의 API 정의(api/api_request/api_response)를 의미 기반으로 검색. 헤더 선택 프로젝트로 강제 스코핑되며(다른 프로젝트 종속 화면과 동일 원칙, SUPER_ADMIN도 예외 없음), 그 안에서 호출자의 실제 role_code로 다시 걸러진다(role_code≤api_stage인 API만 노출). project_id 미선택(SUPER_ADMIN "전체 프로젝트" 상태) 시 검색 UI 대신 "프로젝트를 선택하세요" 안내만 표시.
- **노출 조건:** 서버 `RAG_ENABLED`와 클라이언트 `VITE_RAG_ENABLED`가 둘 다 `true`일 때만 노출·등록된다(SCR-150과 동일 원칙).
- **연관 API:**

  | Method | Endpoint    | 설명                       |
  | ------ | ----------- | -------------------------- |
  | GET    | /api-search | API 정의 검색(rag_server 프록시, project_id 필수) |

---

## 2.4 내 계정

### SCR-200. 내 계정

- **Route:** `/my-account`
- **접근:** SUPER_ADMIN, DEVELOPER, APPROVER, OPERATOR
- **주요 기능:** 내 정보 조회 (이름 / 이메일 / 소속 회사 / 최근 로그인), 비밀번호 변경, 로그아웃
- **연관 API:**

  | Method | Endpoint       | 설명          |
  | ------ | -------------- | ------------- |
  | GET    | /auth/me       | 내 정보 조회  |
  | PATCH  | /auth/password | 비밀번호 변경 |
  | POST   | /auth/logout   | 로그아웃      |
