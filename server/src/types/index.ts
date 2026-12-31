/**
 * 인증 미들웨어가 req.user에 설정하는 사용자 컨텍스트.
 * 인증이 필요한 모든 라우트에서 req.user를 통해 접근한다.
 * @author trisakion
 */
export interface RequestUser {
  /** 사용자 ID */
  user_id: number;
  /** 소속 회사 ID */
  company_id: number;
  /** 역할 코드 (10=SUPER_ADMIN, 20=DEVELOPER, 30=APPROVER, 40=OPERATOR) */
  role_code: number;
  /** 현재 세션 ID */
  session_id: number;
}

/**
 * Access Token(JWT)의 페이로드 구조.
 * signAccessToken 발급 및 verifyAccessToken 검증 시 사용한다.
 * @author trisakion
 */
export interface AccessTokenPayload {
  /** 토큰 고유 식별자 (UUID v4) — 세션 조회 키로 사용 */
  jti: string;
  /** 사용자 ID */
  user_id: number;
  /** 소속 회사 ID */
  company_id: number;
  /** 역할 코드 */
  role_code: number;
}

/**
 * user 테이블 전체 컬럼을 나타내는 DB 조회 행 타입.
 * password_hash가 포함되므로 API 응답에 직접 사용하지 않는다.
 * @author trisakion
 */
export interface UserRow {
  /** 사용자 ID */
  user_id: number;
  /** 소속 회사 ID */
  company_id: number;
  /** 가입 신청 프로젝트 ID (없으면 null) */
  requested_project_id: number | null;
  /** 로그인 ID */
  login_id: string;
  /** bcrypt 해시된 비밀번호 */
  password_hash: string;
  /** 사용자명 */
  user_name: string;
  /** 이메일 */
  email: string;
  /** 휴대폰 번호 (DB에는 AES-256-GCM 암호문(Base64)으로 저장, 서비스 레이어에서 복호화) */
  phone_number: string;
  /** 부서 (없으면 null) */
  department: string | null;
  /** 직급 (없으면 null) */
  position: string | null;
  /** 계정 상태 (0=가입승인대기, 1=정상, 2=가입반려, 3=사용중지) */
  status: number;
  /** 역할 코드 (10=SUPER_ADMIN, 20=DEVELOPER, 30=APPROVER, 40=OPERATOR) */
  role_code: number;
  /** 마지막 로그인 일시 (없으면 null) */
  last_login_at: Date | null;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * API 응답용 사용자 공개 정보 타입. password_hash를 제외한 UserRow.
 * @author trisakion
 */
export interface UserPublicRow extends Omit<UserRow, "password_hash"> {}

/**
 * user_session 테이블에서 인증 미들웨어가 필요로 하는 최소 조회 행 타입.
 * @author trisakion
 */
export interface SessionRow {
  /** 세션 ID */
  session_id: number;
  /** 사용자 ID */
  user_id: number;
  /** 세션 상태 (0=로그아웃, 1=사용중) */
  session_status: number;
  /** 사용자 계정 상태 (0=가입승인대기, 1=정상, 2=가입반려, 3=사용중지) */
  user_status: number;
}

/**
 * Refresh Token 검증 시 사용하는 세션 + 사용자 결합 조회 행 타입.
 * Access Token 재발급에 필요한 company_id, role_code를 추가로 포함한다.
 * @author trisakion
 */
export interface SessionWithUserRow extends SessionRow {
  /** 소속 회사 ID */
  company_id: number;
  /** 역할 코드 */
  role_code: number;
  /** 조회 시점의 Access Token JTI (동시 refresh 감지용 낙관적 동시성 체크에 사용) */
  access_token_jti: string;
}

/**
 * project 테이블 조회 행 타입. company JOIN 포함.
 * @author trisakion
 */
export interface ProjectRow {
  /** 프로젝트 ID */
  project_id: number;
  /** 소속 회사 ID */
  company_id: number;
  /** 소속 회사 코드 */
  company_code: string;
  /** 소속 회사명 */
  company_name: string;
  /** 프로젝트 코드 */
  project_code: string;
  /** 프로젝트명 */
  project_name: string;
  /** API Base URL */
  api_base_url: string;
  /** 설명 */
  description: string | null;
  /** 상태 (1=사용, 0=중지) */
  status: number;
  /** X-API-Key 발급 여부 (0=미발급, 1=발급됨) — 평문/암호문 모두 API 응답에 노출하지 않음, 발급 직후 응답에서만 예외적으로 평문 노출 */
  has_api_key: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * user 테이블 관리 API용 조회 행 타입. company JOIN 포함, password_hash 제외.
 * @author trisakion
 */
export interface UserAdminRow {
  /** 사용자 ID */
  user_id: number;
  /** 소속 회사 ID */
  company_id: number;
  /** 소속 회사 코드 */
  company_code: string;
  /** 소속 회사명 */
  company_name: string;
  /** 가입 신청 프로젝트 ID (상세/수정 응답에만 포함) */
  requested_project_id?: number | null;
  /** 로그인 ID */
  login_id: string;
  /** 사용자명 */
  user_name: string;
  /** 이메일 */
  email: string;
  /** 휴대폰 번호 (DB에는 AES-256-GCM 암호문(Base64)으로 저장, 서비스 레이어에서 복호화) */
  phone_number: string;
  /** 부서 (없으면 null) */
  department: string | null;
  /** 직급 (없으면 null) */
  position: string | null;
  /** 계정 상태 (0=가입승인대기, 1=정상, 2=가입반려, 3=사용중지) */
  status: number;
  /** 마지막 로그인 일시 (없으면 null) */
  last_login_at: Date | null;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * user_role 테이블 조회 행 타입. user/project JOIN 포함.
 * @author trisakion
 */
export interface UserRoleRow {
  /** 사용자 ID */
  user_id: number;
  /** 로그인 ID */
  login_id: string;
  /** 사용자명 */
  user_name: string;
  /** 프로젝트 ID */
  project_id: number;
  /** 프로젝트 코드 */
  project_code: string;
  /** 프로젝트명 */
  project_name: string;
  /** 역할 코드 (20=DEVELOPER, 30=APPROVER, 40=OPERATOR) */
  role_code: number;
  /** 상태 (1=사용, 0=중지) */
  status: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * code_group 테이블 조회 행 타입.
 * @author trisakion
 */
export interface CodeGroupRow {
  /** 코드 그룹 ID */
  code_group_id: number;
  /** 소속 프로젝트 ID */
  project_id: number;
  /** 코드 그룹 코드 */
  code_group_code: string;
  /** 코드 그룹명 */
  code_group_name: string;
  /** 설명 */
  description: string | null;
  /** 상태 (1=사용, 0=중지) */
  status: number;
  /** 생성자 user_id */
  created_by: number;
  /** 수정자 user_id */
  updated_by: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * code_item 테이블 조회 행 타입.
 * @author trisakion
 */
export interface CodeItemRow {
  /** 코드 아이템 ID */
  code_item_id: number;
  /** 소속 코드 그룹 ID */
  code_group_id: number;
  /** 코드 값 */
  code_value: string;
  /** 코드명 */
  code_name: string;
  /** 설명 */
  description: string | null;
  /** 표시 순서 */
  display_order: number;
  /** 상태 (1=사용, 0=중지) */
  status: number;
  /** 생성자 user_id */
  created_by: number;
  /** 수정자 user_id */
  updated_by: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * SP_GET_ACTIVE_CODE_ITEMS 반환 행 타입. 렌더링용 최소 필드만 포함.
 * @author trisakion
 */
export interface ActiveCodeItemRow {
  /** 코드 값 */
  code_value: string;
  /** 코드명 */
  code_name: string;
}

/**
 * SP_GET_ACTIVE_CODE_GROUPS_WITH_ITEMS 반환 행(flat) 타입.
 * 코드그룹당 아이템 수만큼 행이 반복되며, 아이템이 없는 그룹은 code_value/code_name이 null.
 * @author trisakion
 */
export interface ActiveCodeGroupItemFlatRow {
  /** 코드 그룹 ID */
  code_group_id: number;
  /** 코드 그룹 코드 */
  code_group_code: string;
  /** 코드 그룹명 */
  code_group_name: string;
  /** 코드 값 (그룹에 아이템이 없으면 null) */
  code_value: string | null;
  /** 코드명 (그룹에 아이템이 없으면 null) */
  code_name: string | null;
}

/**
 * GET /code-groups/active-with-items 응답 타입 (flat 행을 그룹별로 묶은 결과).
 * @author trisakion
 */
export interface ActiveCodeGroupWithItems {
  /** 코드 그룹 ID */
  code_group_id: number;
  /** 코드 그룹 코드 */
  code_group_code: string;
  /** 코드 그룹명 */
  code_group_name: string;
  /** 해당 그룹의 활성 아이템 목록 */
  items: ActiveCodeItemRow[];
}

/**
 * company 테이블 조회 행 타입.
 * @author trisakion
 */
/** 회원가입 화면(인증 전)에서 company_code로 조회한 결과 - company_id/company_name만 포함 */
export interface CompanyLookupRow {
  company_id: number;
  company_name: string;
}

/** 회원가입 화면(인증 전)에서 project_code로 조회한 결과 - project_id/project_name만 포함 */
export interface ProjectLookupRow {
  project_id: number;
  project_name: string;
}

/** 헤더 콤보박스 등 선택용 활성 프로젝트 조회 결과 - 페이지네이션 없이 전체 반환 */
export interface ActiveProjectRow {
  project_id: number;
  company_id: number;
  project_name: string;
}

/** 사이드바 API 메뉴 등 선택용 활성 API 조회 결과 - 페이지네이션 없이 전체 반환 */
export interface ActiveApiRow {
  api_id: number;
  api_name: string;
  api_stage: number;
}

export interface CompanyRow {
  /** 회사 ID */
  company_id: number;
  /** 회사 코드 */
  company_code: string;
  /** 회사명 */
  company_name: string;
  /** 설명 */
  description: string | null;
  /** 상태 (1=사용, 0=중지) */
  status: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * api 테이블 조회 행 타입
 * @author trisakion
 */
export interface APIRow {
  /** API ID */
  api_id: number;
  /** 프로젝트 ID(수정불가) */
  project_id: number;
  /** API 고유 코드 */
  api_code: string;
  /** API 이름 */
  api_name: string;
  /** 서비스 호출 Endpoint */
  endpoint: string;
  /** API 설명 */
  description: string | null;
  /** API 운영 단계 (20:개발, 30:승인, 40:운영) */
  api_stage: number;
  /** 승인 필요 여부 (0:즉시 실행, 1:승인 필요) */
  is_required_approval: number;
  /** 응답 표시 방식 (1:KEY_VALUE, 2:GRID, 3:EDITABLE_GRID) */
  response_view_type: number;
  /** 편집 그리드 저장 시 호출할 Endpoint (response_view_type=3 전용, 그 외 null) */
  update_endpoint: string | null;
  /** 상태 (1:사용, 0:중지) */
  status: number;
  /** 화면 표시 순서 */
  display_order: number;
  /** 생성자 사용자 ID */
  created_by: number;
  /** 수정자 사용자 ID */
  updated_by: number;
  /** 생성일시 */
  created_at: Date;
  /** 수정일시 */
  updated_at: Date;
}

/**
 * api_request 테이블 조회 행 타입.
 * @author trisakion
 */
export interface APIRequestRow {
  /** API 요청 파라미터 ID */
  api_request_id: number;
  /** 소속 API ID */
  api_id: number;
  /** 파라미터명 (JSON Key) */
  parameter_name: string;
  /** 화면 표시명 */
  parameter_label: string;
  /** 데이터 타입 (1:STRING, 2:NUMBER, 3:BOOLEAN, 4:DATE, 5:DATETIME, 6:JSON) */
  parameter_type: number;
  /** 입력 컴포넌트 타입 (1:TEXT, 2:NUMBER, 3:DATE, 4:DATETIME, 5:SELECT, 6:RADIO, 7:CHECKBOX) */
  component_type: number;
  /** 코드 그룹 ID (0:사용안함) */
  code_group_id: number;
  /** 필수 여부 (0:선택, 1:필수) */
  is_required: number;
  /** 파라미터 설명 */
  description: string | null;
  /** 화면 표시 순서 */
  display_order: number;
  /** 상태 (1:사용, 0:중지) */
  status: number;
  /** 생성자 사용자 ID */
  created_by: number;
  /** 수정자 사용자 ID */
  updated_by: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * api_response 테이블 조회 행 타입.
 * @author trisakion
 */
export interface APIResponseRow {
  /** API 응답 정의 ID */
  api_response_id: number;
  /** 소속 API ID */
  api_id: number;
  /** 응답 항목명 (JSON Key) */
  parameter_name: string;
  /** 화면 표시명 */
  parameter_label: string;
  /** 데이터 타입 (1:STRING, 2:NUMBER, 3:BOOLEAN, 4:DATE, 5:DATETIME, 6:JSON) */
  parameter_type: number;
  /** 코드 그룹 ID (0:사용안함) */
  code_group_id: number;
  /** 응답 항목 설명 */
  description: string | null;
  /** 화면 표시 순서 */
  display_order: number;
  /** 상태 (1:사용, 0:중지) */
  status: number;
  /** 생성자 사용자 ID */
  created_by: number;
  /** 수정자 사용자 ID */
  updated_by: number;
  /** 생성 일시 */
  created_at: Date;
  /** 수정 일시 */
  updated_at: Date;
}

/**
 * api_execution 테이블 조회 행 타입.
 * 목록 조회 시 request_json/response_data는 포함되지 않는다.
 * @author trisakion
 */
export interface APIExecutionRow {
  /** 실행 이력 ID */
  api_execution_id: number;
  /** 소속 API ID */
  api_id: number;
  /** API 이름 스냅샷 */
  api_name: string;
  /** Endpoint 스냅샷 */
  endpoint: string;
  /** 실행 시점 승인 필요 여부 스냅샷 (0:즉시실행, 1:승인필요) */
  is_required_approval: number;
  /** 저장(업데이트) 호출 여부 (0:조회/일반 실행, 1:편집 그리드 저장) */
  is_update_execution: number;
  /** 요청자 user_id (취소 버튼 등 본인 여부 판단용) */
  request_user_id: number;
  /** 요청자 이름 */
  request_user_name: string;
  /** 승인/반려자 이름 (없으면 null) */
  approve_user_name: string | null;
  /** 상태 (10:PENDING, 20:APPROVED - approve_user_name이 null이면 즉시실행 호출 중, 30:REJECTED, 40:SUCCESS, 50:FAILED, 60:CANCELED) */
  status: number;
  /** 요청 파라미터 JSON (상세 조회 시만 포함) */
  request_json?: string;
  /** 응답 데이터 JSON (상세 조회 시만 포함, 없으면 null) */
  response_data?: string | null;
  /** 반려/취소 사유 (없으면 null) */
  reject_reason: string | null;
  /** 에러 메시지 (없으면 null) */
  error_message: string | null;
  /** FAILED(50)가 결과를 확정할 수 없는 실패인지 여부 (0:확실한 실패/성공, 1:결과 모름) - 상세 조회 시만 포함 */
  is_result_unknown?: number;
  /** 다시 보내기(재전송) 횟수 - 상세 조회 시만 포함 */
  retry_count?: number;
  /** 마지막으로 다시 보낸 사용자 이름 (없으면 null) - 상세 조회 시만 포함 */
  retry_user_name?: string | null;
  /** 요청 일시 */
  requested_at: Date;
  /** 승인 일시 (없으면 null) */
  approved_at: Date | null;
  /** 실행 일시 (없으면 null) */
  executed_at: Date | null;
  /** 마지막 다시 보내기 일시 (없으면 null) - 상세 조회 시만 포함 */
  retried_at?: Date | null;
  /** 수정 일시 */
  updated_at: Date;
  /** 서버가 계산한 다시 보내기 가능 여부(권한 제외 조건) - 상세 조회 시만 포함, 화면은 이 값을 그대로 사용 */
  is_retryable?: number;
}

/**
 * log_audit 테이블 조회 행 타입.
 * @author trisakion
 */
export interface LogAuditRow {
  /** 감사 로그 ID */
  log_audit_id: number;
  /** 회사 ID */
  company_id: number;
  /** 프로젝트 ID (company/user 작업 시 null) */
  project_id: number | null;
  /** 프로젝트명 (project_id가 null이면 null) */
  project_name: string | null;
  /** 대상 테이블명 */
  table_name: string;
  /** 대상 PK (복합키는 JSON 문자열) */
  target_id: string;
  /** 대상 표시명 */
  target_name: string;
  /** 작업 유형 (10:CREATE, 20:UPDATE, 30:STATUS_CHANGE) */
  action_type: number;
  /** 변경 전 데이터 JSON (CREATE 시 null, 상세 조회 시만 포함) */
  before_json?: string | null;
  /** 변경 후 데이터 JSON (상세 조회 시만 포함) */
  after_json?: string;
  /** 작업 수행 사용자 이름 (탈퇴 등으로 사용자가 없으면 null) */
  created_by_name: string | null;
  /** 생성 일시 */
  created_at: Date;
}

/**
 * server/가 rag_server에 POST /apis/reindex(단건 push)·GET /internal/apis(전체 pull) 양쪽에서
 * 공통으로 보내는 완성된 API 데이터 형태. rag_server 쪽 동명 타입(rag_server/src/types/index.ts의
 * ApiReindexPushBody)과 필드가 정확히 일치해야 한다 — MSA 경계상 두 프로젝트가 독립적으로
 * 이 계약을 유지한다(공유 패키지 없음).
 * @author trisakion
 */
export interface ApiReindexPushBody {
  api_id: number;
  project_id: number;
  project_name: string;
  api_code: string;
  api_name: string;
  endpoint: string;
  description: string | null;
  api_stage: number;
  status: number;
  requests: Array<{ parameter_name: string; parameter_label: string; description: string | null }>;
  responses: Array<{ parameter_name: string; parameter_label: string; description: string | null }>;
}

/**
 * SP_GET_LOG_AUDIT_SYNC_SNAPSHOT(database_log) 조회 행 — before_json/after_json 포함,
 * GET /internal/log-audits 전체 스냅샷 pull과 아웃박스 워커 push 본문 조립에 공통으로 쓰인다.
 * @author trisakion
 */
export interface LogAuditSyncSnapshotRow {
  log_audit_id: number;
  company_id: number;
  project_id: number | null;
  project_name: string | null;
  table_name: string;
  target_id: string;
  target_name: string | null;
  action_type: number;
  before_json: string | null;
  after_json: string;
  created_by_name: string | null;
  created_at: Date;
}

/**
 * server/가 rag_server에 POST /log-audits/reindex(단건 push)·GET /internal/log-audits(전체 pull) 양쪽에서
 * 공통으로 보내는 완성된 감사 로그 데이터 형태. rag_server 쪽 동명 타입(rag_server/src/types/index.ts의
 * LogAuditReindexPushBody)과 필드가 정확히 일치해야 한다(ApiReindexPushBody와 동일한 MSA 경계 원칙).
 * embed_text는 server/가 before_json/after_json을 diff 문장화한 결과 — rag_server는 이 값을 그대로
 * 받아 임베딩할 뿐 before_json/after_json 원본은 절대 받지 않는다.
 * @author trisakion
 */
export interface LogAuditReindexPushBody {
  log_audit_id: number;
  company_id: number;
  project_id: number | null;
  project_name: string | null;
  table_name: string;
  target_id: string;
  target_name: string | null;
  action_type: number;
  created_by_name: string | null;
  created_at: string;
  embed_text: string;
}

/**
 * 비즈니스 로직 오류를 표현하는 기본 오류 클래스.
 * result(비즈니스 오류 코드)와 httpStatus를 함께 보유하여 errorHandler에서 일관된 응답을 생성한다.
 * @author trisakion
 */
export class AppError extends Error {
  constructor(
    /** 비즈니스 오류 코드 (API 응답의 result 필드에 포함) */
    readonly result: number,
    message: string,
    /** HTTP 상태 코드 */
    readonly httpStatus: number,
    /** 원인이 된 원본 오류 (예: DB 드라이버 예외) */
    options?: { cause?: unknown },
  ) {
    super(message, options);
    this.name = "AppError";
  }

  /**
   * 로그·콘솔 출력용 문자열 표현. cause가 있으면 구분선으로 감싸 함께 표시한다.
   * (뒤에 이어붙는 자신의 err.stack과 시각적으로 섞이지 않도록 위아래 구분선을 둔다.)
   * @author trisakion
   * @returns "{name}: [{result}] {message}\n----- cause -----\n...\n------------------" 형태 문자열
   */
  override toString(): string {
    const base = `${this.name}: [${this.result}] ${this.message}`;
    if (this.cause === undefined)
      return base;
    const causeStr = this.cause instanceof Error ? this.cause.stack ?? this.cause.message : String(this.cause);
    const line = "-".repeat(50);
    return `${base}\n${line} cause ${line}\n${causeStr}\n${line}${"-".repeat(7)}${line}\n`;
  }

  /**
   * JSON.stringify 시 사용되는 직렬화 표현. cause가 Error면 name/message만 뽑아 담는다.
   * @author trisakion
   * @returns 직렬화 가능한 오류 정보 객체
   */
  toJSON(): Record<string, unknown> {
    return {
      name: this.name,
      result: this.result,
      httpStatus: this.httpStatus,
      message: this.message,
      cause:
        this.cause instanceof Error
          ? { name: this.cause.name, message: this.cause.message }
          : this.cause,
    };
  }
}

/**
 * DB 레이어에서 발생하는 오류를 표현하는 클래스. AppError를 상속한다.
 * errorHandler에서 instanceof AppError로 일괄 처리되며, err.name으로 출처를 구분할 수 있다.
 * @author trisakion
 */
export class DBError extends AppError {
  constructor(result: number, message: string, httpStatus: number, options?: { cause?: unknown }) {
    super(result, message, httpStatus, options);
    this.name = "DBError";
  }
}
