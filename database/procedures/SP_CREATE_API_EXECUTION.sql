DROP PROCEDURE IF EXISTS SP_CREATE_API_EXECUTION;
DELIMITER $
CREATE PROCEDURE SP_CREATE_API_EXECUTION(
    IN  i_api_id            BIGINT,    -- 실행할 API ID
    IN  i_request_user_id   BIGINT,    -- 요청자 user_id
    IN  i_request_json      LONGTEXT,  -- 요청 파라미터 JSON
    IN  i_role_code         INT,       -- 요청자 역할 코드
    IN  i_company_id        BIGINT,    -- 요청자 company_id (접근 검사용)
    IN  i_is_update         TINYINT    -- 1이면 api.update_endpoint로 실행(편집 그리드 저장), 0이면 api.endpoint로 일반 실행
) COMMENT 'API 실행 생성 - 검증, 스냅샷 저장, 즉시실행 여부 반환'
BEGIN
-- --------------------------------- --
-- 명칭 : SP_CREATE_API_EXECUTION
-- 작성 : 2026-06-30 trisakion
-- 수정 : 2026-07-15 trisakion - project.api_key(암호문) 반환 추가, callExternalApi가 복호화해 X-API-Key 헤더로 사용
-- 수정 : 2026-07-17 trisakion - role_code 조회를 FN_GET_PROJECT_ROLE_CODE() 호출로 공용화
-- 수정 : 2026-08-19 trisakion - 프로젝트 company 접근 검사 인라인 조건을 FN_HAS_COMPANY_ROLE() 호출로
--        공용화(sp-convention-validator 지적, 다른 SP들만 적용돼 있던 게 이 SP는 누락돼 있었음)
-- 수정 : 2026-09-29 trisakion - i_is_update 추가. 1이면 response_view_type=3 + update_endpoint 필수(30003)
--        검증 후 update_endpoint를 endpoint 스냅샷으로 사용 — 편집 그리드 저장 버튼이 같은 api_id를
--        그대로 호출해 승인/이력/감사 파이프라인을 조회 실행과 동일하게 타도록 함(별도 저장용 API 불필요)
-- 수정 : 2026-12-25 trisakion - 최종 SELECT에 v_project_id AS project_id 추가. api_key(AES-256-GCM)를
--        복호화하려면 암호화 시점과 동일한 AAD("project.api_key:{project_id}")가 필요한데, 이 SP가
--        project_id를 반환하지 않으면 서비스 레이어가 복호화를 못 한다 — api_base_url/api_key만 반환하던
--        기존 계약에 project_id를 추가
-- 수정 : 2026-12-28 trisakion - idempotency_key(UUID) 생성 후 저장 + 최종 SELECT에 반환 추가. 게임서버가
--        X-GM-Idempotency-Key로 재전송(타임아웃 후 재시도 등)을 중복 처리하지 않도록 매 실행 생성 시점에
--        한 번만 발급한다 — 클라이언트 응답에는 포함하지 않는다(서비스 레이어가 destructure로 제외)
-- 수정 : 2026-12-31 trisakion - 즉시실행(v_is_immediate=1) 건을 10(PENDING) 대신 바로 20(승인됨 또는
--        즉시실행 호출 중)으로 INSERT. 종전에는 즉시실행 건도 10으로 들어간 뒤 서비스 레이어가 외부 호출
--        응답을 기다리는 동안 그 10 상태가 그대로 남아 있어, 그 사이 승인 대기 목록에 노출되고
--        승인/반려/취소가 전부 통과해버렸다(승인 시 외부 API가 한 번 더 호출돼 멱등 키를 보지 않는
--        게임서버에서는 중복 처리 위험, 반려/취소는 외부에서는 처리됐는데 이력만 반려/취소로 남고 결과
--        저장은 31009로 실패하는 불일치가 생김). 처음부터 20으로 INSERT하면 approve/reject/cancel이 이미
--        전부 "status=10일 때만" 조건이라 이 건들을 자동으로 제외해 SP 수정 없이 막힌다. approve_user_id/
--        approved_at은 INSERT 컬럼 목록에 없어 그대로 NULL — 즉시실행인지 승인을 거친 20인지는
--        approve_user_id IS NULL 여부로 구분한다.
-- 내용 : API 실행 이력 생성
--        api 존재·활성 검사 (31006, 30003)
--        i_is_update=1인데 response_view_type != 3 또는 update_endpoint 없음 (30003)
--        대상 프로젝트 실제 권한 재검증 (20001, SUPER_ADMIN 제외 — i_role_code는 세션 전역값이라
--        다른 프로젝트 권한으로 이 프로젝트의 api_stage 게이트를 통과하지 못하도록 user_role을 다시 조회)
--        api_stage 역할 접근 검사 (20001, 프로젝트 실제 권한 기준)
--        프로젝트 company 접근 검사 (20001, SUPER_ADMIN 제외)
--        api_name/endpoint(is_update에 따라 endpoint 또는 update_endpoint)/is_update_execution 스냅샷 저장
--        idempotency_key = UUID() 발급
--        is_immediate: is_required_approval=0 또는 OPERATOR(40) 아닌 경우 1 (프로젝트 실제 권한 기준)
--        is_immediate=1이면 status=20으로, 아니면 10(PENDING)으로 INSERT (approve_user_id/approved_at은 NULL 유지)
-- 테이블 적용 순서 : api_execution
-- --------------------------------- --

    DECLARE v_now                   DATETIME      DEFAULT NOW();
    DECLARE v_idempotency_key       CHAR(36)      DEFAULT UUID();
    DECLARE v_api_name              VARCHAR(200);
    DECLARE v_endpoint              VARCHAR(500);
    DECLARE v_update_endpoint       VARCHAR(500);
    DECLARE v_response_view_type    TINYINT;
    DECLARE v_target_endpoint       VARCHAR(500);
    DECLARE v_api_stage             TINYINT;
    DECLARE v_is_required_approval  TINYINT;
    DECLARE v_api_status            TINYINT;
    DECLARE v_project_id            BIGINT;
    DECLARE v_project_company_id    BIGINT;
    DECLARE v_api_base_url          VARCHAR(255);
    DECLARE v_api_key               VARCHAR(255);
    DECLARE v_is_immediate          TINYINT;
    DECLARE v_actual_role_code      INT;

    DECLARE sql_state      CHAR(5)       DEFAULT '00000';
    DECLARE error_no       INT           DEFAULT 0;
    DECLARE error_message  VARCHAR(255)  DEFAULT '';
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            sql_state     = RETURNED_SQLSTATE,
            error_no      = MYSQL_ERRNO,
            error_message = MESSAGE_TEXT;
        ROLLBACK;
        SELECT 99 AS RESULT, sql_state AS SQL_STATE, error_no AS ERROR_NO, error_message AS ERROR_MESSAGE;
    END;

    transaction_block: BEGIN

        SELECT a.`api_name`, a.`endpoint`, a.`update_endpoint`, a.`response_view_type`, a.`api_stage`, a.`is_required_approval`,
               a.`status`, a.`project_id`, p.`company_id`, p.`api_base_url`, p.`api_key`
        INTO   v_api_name, v_endpoint, v_update_endpoint, v_response_view_type, v_api_stage, v_is_required_approval,
               v_api_status, v_project_id, v_project_company_id, v_api_base_url, v_api_key
        FROM `api` a
        JOIN `project` p ON p.`project_id` = a.`project_id`
        WHERE a.`api_id` = i_api_id;

        IF v_project_id IS NULL THEN
            SELECT 31006 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF v_api_status != 1 THEN
            SELECT 30003 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF i_is_update = 1 AND (v_response_view_type != 3 OR v_update_endpoint IS NULL) THEN
            SELECT 30003 AS RESULT;
            LEAVE transaction_block;
        END IF;

        SET v_target_endpoint = IF(i_is_update = 1, v_update_endpoint, v_endpoint);

        -- 대상 프로젝트 실제 권한 재검증 — i_role_code(세션 전역 role_code, 가진 프로젝트 중 최고 권한)를
        -- 그대로 신뢰하면 다른 프로젝트의 권한으로 이 프로젝트의 api_stage 게이트를 통과할 수 있다.
        -- SUPER_ADMIN은 user_role 배정 없이 항상 허용.
        IF i_role_code = 10 THEN
            SET v_actual_role_code = 10;
        ELSE
            SET v_actual_role_code = FN_GET_PROJECT_ROLE_CODE(i_request_user_id, v_project_id);
        END IF;

        IF v_actual_role_code IS NULL THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;

        -- api_stage 역할 접근 검사 (프로젝트 실제 권한 기준)
        IF v_api_stage = 20 AND v_actual_role_code NOT IN (10, 20) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;
        IF v_api_stage = 30 AND v_actual_role_code NOT IN (10, 20, 30) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;

        -- 프로젝트 company 접근 검사 (SUPER_ADMIN 제외)
        IF NOT FN_HAS_COMPANY_ROLE(i_role_code, i_request_user_id, i_company_id, v_project_company_id) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;

        -- is_required_approval=0 또는 OPERATOR(40)가 아닌 경우 즉시 실행 (프로젝트 실제 권한 기준)
        SET v_is_immediate = IF(v_is_required_approval = 0 OR v_actual_role_code != 40, 1, 0);

        START TRANSACTION;

            INSERT INTO `api_execution` (
                `api_id`, `api_name`, `endpoint`, `is_required_approval`, `is_update_execution`, `idempotency_key`,
                `request_user_id`, `status`, `request_json`, `requested_at`, `updated_at`
            ) VALUES (
                i_api_id, v_api_name, v_target_endpoint, v_is_required_approval, i_is_update, v_idempotency_key,
                i_request_user_id, IF(v_is_immediate = 1, 20, 10), i_request_json, v_now, v_now
            );

        COMMIT;

        SELECT 0 AS RESULT;
        SELECT ae.`api_execution_id`, ae.`api_id`, ae.`api_name`, ae.`endpoint`, ae.`is_required_approval`, ae.`is_update_execution`,
               ae.`request_user_id`, ae.`approve_user_id`, ae.`status`,
               ae.`request_json`, ae.`response_data`, ae.`reject_reason`, ae.`error_message`,
               ae.`requested_at`, ae.`approved_at`, ae.`executed_at`, ae.`updated_at`,
               v_api_base_url AS api_base_url, v_api_key AS api_key, v_project_id AS project_id, v_is_immediate AS is_immediate,
               ae.`idempotency_key` AS idempotency_key
        FROM `api_execution` ae
        WHERE ae.`api_execution_id` = LAST_INSERT_ID();

    END;

END$

DELIMITER ;
