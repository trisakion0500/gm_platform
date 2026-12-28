# 14_MENU_PERMISSION.md

# 권한별 메뉴 리스트

---

# 1. 역할 정의

| Role Code | Role Name   | 설명                                        |
| --------- | ----------- | ------------------------------------------- |
| 10        | SUPER_ADMIN | 모든 회사 / 프로젝트 / API 접근 가능        |
| 20        | DEVELOPER   | API 정의 관리, 승인, 실행                   |
| 30        | APPROVER    | API 승인 / 반려                             |
| 40        | OPERATOR    | API 실행 요청 및 결과 조회                  |

---

# 2. 관리 메뉴

시스템 및 조직 운영에 필요한 기능. 주로 SUPER_ADMIN이 사용한다.

## 2.1 회사 관리

| 메뉴           | SUPER_ADMIN     | DEVELOPER        | APPROVER        | OPERATOR        |
| -------------- | :-----------:   | :--------------: | :-------------: | :-------------: |
| 회사 목록 조회 | O (전체)        | O (본인 회사만)  | O (본인 회사만) | O (본인 회사만) |
| 회사 상세 조회 | O (전체)        | O (본인 회사만)  | O (본인 회사만) | O (본인 회사만) |
| 회사 등록      | O               | -                | -               | -               |
| 회사 수정      | O               | -                | -               | -               |

> APPROVER / OPERATOR 의 목록·상세 조회는 "회사 관리" 관리 화면 접근이 아니라, 헤더의 회사 표시·콤보박스 구성을 위한 API 레벨 허용이다. 이 두 역할은 회사 관리 화면(SCR-010~012) 자체에는 접근하지 않는다.

---

## 2.2 프로젝트 관리

| 메뉴               | SUPER_ADMIN | DEVELOPER      | APPROVER       | OPERATOR       |
| ------------------ | :---------: | :------------: | :------------: | :------------: |
| 프로젝트 목록 조회 | O (전체)    | O (실제 DEVELOPER 배정만) | -              | -              |
| 프로젝트 상세 조회 | O (전체)    | O (실제 DEVELOPER 배정만) | -              | -              |
| 프로젝트 등록      | O           | -              | -              | -              |
| 프로젝트 수정      | O           | -              | -              | -              |

> `GET /projects`, `GET /projects/:project_id`는 SUPER_ADMIN/DEVELOPER 전용 라우트다(APPROVER/OPERATOR는 403). SUPER_ADMIN 외에는 "본인 소속 회사의 프로젝트 전체"도 "본인이 어떤 역할로든 배정된 프로젝트 전체"도 아니라 "본인이 실제 DEVELOPER(20) role로 배정된 프로젝트만" 반환된다(`user_role.status=1` 기준). 같은 프로젝트에 DEVELOPER가 아닌 다른 역할(APPROVER/OPERATOR)로 배정돼 있어도 이 화면에서는 조회되지 않는다.
> APPROVER/OPERATOR가 API 선택·실행 이력 조회·승인 대기 목록 진입 시 프로젝트를 선택하는 경로는 이 API가 아니라 헤더 콤보박스 전용 `GET /companies/active-header-data`다.

---

## 2.3 사용자 관리

| 메뉴                  | SUPER_ADMIN        | DEVELOPER           | APPROVER | OPERATOR |
| --------------------- | :----------------: | :-----------------: | :------: | :------: |
| 사용자 목록 조회 (상태 필터로 승인대기 포함 조회) | O (전체 status) | O (본인 회사 전체 status) | -   | -        |
| 가입 승인             | O                  | -                   | -        | -        |
| 가입 반려             | O                  | -                   | -        | -        |
| 사용자 수정           | O                  | -                   | -        | -        |
| 비밀번호 강제 초기화  | O                  | -                   | -        | -        |

---

## 2.4 사용자 권한 관리

| 메뉴          | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR |
| ------------- | :---------: | :-------: | :------: | :------: |
| 권한 목록 조회 | O          | O (본인 회사 스코핑) | -         | -        |
| 권한 등록      | O          | -         | -        | -        |
| 권한 수정      | O          | -         | -        | -        |

---

## 2.5 감사 로그

| 메뉴               | SUPER_ADMIN | DEVELOPER  | APPROVER   | OPERATOR |
| ------------------ | :---------: | :--------: | :--------: | :------: |
| 감사 로그 목록 조회 | O (전체)   | O (프로젝트 로그: 실제 배정만 / company·user 로그: 자사만) | O (프로젝트 로그: 실제 배정만 / company·user 로그: 자사만) | -        |
| 감사 로그 상세 조회 | O          | O (동일)   | O (동일)   | -        |
| 감사 로그 검색      | O          | O (동일)   | O (동일)   | -        |

> APPROVER 의 감사 로그 조회는 관리 목적이 아니라 API 승인·반려 판단 시 변경 이력을 참조하기 위한 목적으로 오픈된 것이다.
> `project_id`가 있는 로그(api/api_request/api_response/code_group/code_item/project 등 프로젝트 소속 엔티티 변경)는 "자사 소속"이 아니라 "해당 프로젝트에 role_code≤30(SUPER_ADMIN/DEVELOPER/APPROVER)으로 실제 배정"되어 있어야 조회 가능하다 — 세션 role_code(로그인 시 고정되는, 여러 프로젝트 중 최고 권한 하나)와 정확히 같을 필요는 없다. `project_id`가 없는 로그(company/user 테이블 변경)는 기존대로 회사 스코핑만 적용된다.
> **감사 로그 검색**(`GET /log-audit-search`, SCR-042)은 목록·상세와 동일한 권한 판정을 그대로 재사용한다(`resolveAllowedProjectIds()` 공유). 헤더의 회사/프로젝트 선택으로 검색 범위를 좁힐 수 있지만, 이 narrow 조건은 항상 위 권한 범위와의 교집합으로만 작용해 권한 밖 데이터를 노출하지 않는다. `RAG_ENABLED`/`VITE_RAG_ENABLED`가 둘 다 `true`일 때만 노출된다(§3.5 참고).

---

# 3. 비관리 메뉴

GM Tool의 핵심 업무 기능. 역할에 따라 접근 범위가 다르다.

## 3.1 API 관리

| 메뉴                    | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR |
| ----------------------- | :---------: | :-------: | :------: | :------: |
| API 목록 조회           | O           | O         | O        | O        |
| API 상세 조회           | O           | O         | O        | O        |
| API 등록                | O           | O         | -        | -        |
| API 수정                | O           | O         | -        | -        |
| Request 파라미터 등록   | O           | O         | -        | -        |
| Request 파라미터 수정   | O           | O         | -        | -        |
| Response 파라미터 등록  | O           | O         | -        | -        |
| Response 파라미터 수정  | O           | O         | -        | -        |

---

## 3.2 API 실행

api_stage 별 실행 가능 역할

| api_stage   | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR |
| ----------- | :---------: | :-------: | :------: | :------: |
| 20 (개발)   | O           | O         | -        | -        |
| 30 (승인)   | O           | O         | O        | -        |
| 40 (운영)   | O           | O         | O        | O        |

실행 이력 및 승인

| 메뉴               | SUPER_ADMIN | DEVELOPER  | APPROVER   | OPERATOR     |
| ------------------ | :---------: | :--------: | :--------: | :----------: |
| 실행 이력 목록 조회 | O (전체)   | O (역할보유 프로젝트만) | O (역할보유 프로젝트만) | O (역할보유 프로젝트 내 본인만) |
| 실행 이력 상세 조회 | O          | O          | O          | O            |
| 승인 대기 목록     | O           | O          | O          | -            |
| 실행 승인          | O           | O          | O          | -            |
| 실행 반려          | O           | O          | O          | -            |
| 실행 취소          | O (요청자)  | O (요청자) | O (요청자) | O (요청자)   |
| 다시 보내기        | O           | O          | O          | O (요청자)   |

> SUPER_ADMIN 외에는 "본인 소속 회사"가 아니라 "본인이 실제 활성 `user_role`을 가진 프로젝트"만 반환된다(company 단위가 아닌 project 단위 스코핑, 감사 로그와 달리 role_code 종류는 가리지 않고 배정 여부만 검사). OPERATOR는 여기에 더해 본인이 요청한 건으로 한 번 더 좁혀진다.
>
> "다시 보내기"는 FAILED(50) + `is_result_unknown=1`(결과를 확정할 수 없는 실패) 건만 대상이며, OPERATOR는 본인이 요청한 건만 가능하다 — 역할 판정은 실행 승인/반려와 동일하게 대상 프로젝트의 실제 `user_role` 기준이다(`docs/11_API_SPEC_Part3.md` §11 참고).

---

## 3.3 코드 관리

아래 표는 API 레벨 허용 범위다(`GET /code-groups`, `GET /code-groups/:id`, `GET /code-items`, `GET /code-items/:id` 모두 전 역할 허용). 다만 이를 사용하는 **관리 화면**(`/admin/code-groups`, SCR-130) 자체는 SUPER_ADMIN/DEVELOPER 전용 `RoleGuard`로 막혀 있어, APPROVER/OPERATOR는 이 화면에는 전혀 접근할 수 없다. 두 역할의 실제 코드값 참조는 이 화면이 아니라 `GET /code-groups/active-with-items`(전 역할 허용, 프로젝트 단위 일괄 조회 전용 엔드포인트)를 통해 API 실행 화면(SCR-100)에서 별도로 이뤄진다.

| 메뉴                    | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR |
| ----------------------- | :---------: | :-------: | :------: | :------: |
| 코드 그룹 목록 조회     | O           | O         | O        | O        |
| 코드 그룹 상세 조회     | O           | O         | O        | O        |
| 코드 그룹 등록          | O           | O         | -        | -        |
| 코드 그룹 수정          | O           | O         | -        | -        |
| 코드 아이템 목록 조회   | O           | O         | O        | O        |
| 코드 아이템 상세 조회   | O           | O         | O        | O        |
| 코드 아이템 등록        | O           | O         | -        | -        |
| 코드 아이템 수정        | O           | O         | -        | -        |

---

## 3.4 내 계정

| 메뉴            | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR |
| --------------- | :---------: | :-------: | :------: | :------: |
| 내 정보 조회    | O           | O         | O        | O        |
| 비밀번호 변경   | O           | O         | O        | O        |
| 로그아웃        | O           | O         | O        | O        |

---

## 3.5 검색

rag_server(자연어 검색) 연동 화면. `RAG_ENABLED`(서버)와 `VITE_RAG_ENABLED`(클라이언트)가 둘 다 `true`일 때만 메뉴 노출·라우트 등록·API 자체가 활성화된다 — 하나라도 `false`면 메뉴 항목이 빠지고 직접 URL 진입도 404로 처리된다(`21_RAG_SERVER.md` 참고).

| 메뉴          | SUPER_ADMIN | DEVELOPER | APPROVER | OPERATOR | 비고 |
| ------------- | :---------: | :-------: | :------: | :------: | ---- |
| 문서 검색 (SCR-150) | O | O | O | O | 권한 스코핑 없음 — 설계 문서는 공개 자료 |
| API 검색 (SCR-151)  | O | O | O | O | 헤더 선택 프로젝트로 강제 스코핑, 그 안에서 role_code≤api_stage인 API만 노출 |
| 감사 로그 검색 (SCR-042) | O | O (§2.5와 동일 스코핑) | O (§2.5와 동일 스코핑) | - | `/admin/audit-logs` 하위 — 관리 메뉴 §2.5 참고 |
