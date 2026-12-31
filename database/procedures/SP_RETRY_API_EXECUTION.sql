DROP PROCEDURE IF EXISTS SP_RETRY_API_EXECUTION;
DELIMITER $
CREATE PROCEDURE SP_RETRY_API_EXECUTION(
    IN  i_api_execution_id  BIGINT,  -- 다시 보낼 실행 이력 ID
    IN  i_retry_user_id     BIGINT,  -- 다시 보내는 사용자 user_id
    IN  i_caller_role_code  INT      -- 호출자 역할 코드 (10=SUPER_ADMIN 외에는 대상 프로젝트 실제 권한 재검증)
) COMMENT '결과를 모르는 실패(FAILED+is_result_unknown=1) 재전송 - status 50→20, retry_count/retry_user_id/retried_at 기록'
BEGIN
-- --------------------------------- --
-- 명칭 : SP_RETRY_API_EXECUTION
-- 작성 : 2026-12-28 trisakion
-- 수정 : 2026-12-31 trisakion - UPDATE의 WHERE절에 is_result_unknown = 1도 추가(TOCTOU 재검증). 종전에는
--        앞의 조회 단계에서만 is_result_unknown=1을 확인하고 UPDATE의 WHERE절에는 status=50만 있어,
--        조회와 UPDATE 사이에 다른 요청(예: 같은 건을 겨냥한 동시 재시도, 또는 외부 응답이 뒤늦게 도착해
--        SP_UPDATE_API_EXECUTION_RESULT가 is_result_unknown=0인 확실한 결과로 덮어쓰는 경우)이 끼어들면
--        확실한 실패/성공 건까지 재전송 대상으로 잘못 되돌릴 수 있었다.
-- 내용 : 결과를 모르는 실패(FAILED(50)+is_result_unknown=1)를 같은 idempotency_key로 다시 호출할 수 있도록
--        status를 20(APPROVED)로 되돌린다 — 이미 승인된 내용을 한 글자도 바꾸지 않고(요청 본문을 받지 않음)
--        그대로 재전송하는 것이므로 재승인을 요구하지 않는다(approve_user_id는 원래 값을 그대로 둔다).
--        실행 이력 없음 → 31009
--        status != 50 OR is_result_unknown != 1 OR idempotency_key IS NULL OR is_update_execution = 1
--          OR COALESCE(approved_at, requested_at) 기준 7일 초과 → 31009
--          (PENDING/편집 그리드 저장/이미 확실한 결과/키 없음/기한 초과를 전부 "재전송 불가 상태"로 묶어
--           기존 approve/reject의 존재 은닉 정책과 동일하게 31009로 통일)
--        api 비활성(status != 1) → 30003 (SP_CREATE_API_EXECUTION과 동일 규칙)
--        대상 프로젝트 실제 권한 없음(SUPER_ADMIN 제외) → 31009 (이력 존재 자체를 숨김, approve/reject와 동일)
--        OPERATOR(40) : 본인 요청 건이 아니면 31009
--        api_stage 역할 접근 검사 → 20001 (SP_CREATE_API_EXECUTION과 동일 규칙)
--        api_base_url/api_key/project_id/idempotency_key 반환 (서비스가 같은 request_json으로 재호출)
-- 테이블 적용 순서 : api_execution
-- --------------------------------- --

    DECLARE v_now               DATETIME      DEFAULT NOW();
    DECLARE v_status            TINYINT;
    DECLARE v_is_result_unknown TINYINT;
    DECLARE v_idempotency_key   CHAR(36);
    DECLARE v_is_update         TINYINT;
    DECLARE v_request_user_id   BIGINT;
    DECLARE v_approved_at       DATETIME;
    DECLARE v_requested_at      DATETIME;
    DECLARE v_api_status        TINYINT;
    DECLARE v_api_stage         TINYINT;
    DECLARE v_project_id        BIGINT;
    DECLARE v_api_base_url      VARCHAR(255);
    DECLARE v_api_key           VARCHAR(255);
    DECLARE v_actual_role_code  INT;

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

        SELECT ae.`status`, ae.`is_result_unknown`, ae.`idempotency_key`, ae.`is_update_execution`,
               ae.`request_user_id`, ae.`approved_at`, ae.`requested_at`,
               a.`status`, a.`api_stage`, a.`project_id`, p.`api_base_url`, p.`api_key`
        INTO   v_status, v_is_result_unknown, v_idempotency_key, v_is_update,
               v_request_user_id, v_approved_at, v_requested_at,
               v_api_status, v_api_stage, v_project_id, v_api_base_url, v_api_key
        FROM `api_execution` ae
        JOIN `api` a ON a.`api_id` = ae.`api_id`
        JOIN `project` p ON p.`project_id` = a.`project_id`
        WHERE ae.`api_execution_id` = i_api_execution_id;

        IF v_project_id IS NULL THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF v_status != 50 OR v_is_result_unknown != 1 OR v_idempotency_key IS NULL OR v_is_update = 1
           OR v_now > (COALESCE(v_approved_at, v_requested_at) + INTERVAL 7 DAY) THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF v_api_status != 1 THEN
            SELECT 30003 AS RESULT;
            LEAVE transaction_block;
        END IF;

        -- 대상 프로젝트 실제 권한 재검증 (SP_CREATE_API_EXECUTION과 동일 이유 - 세션 role_code는 신뢰하지 않음)
        IF i_caller_role_code = 10 THEN
            SET v_actual_role_code = 10;
        ELSE
            SET v_actual_role_code = FN_GET_PROJECT_ROLE_CODE(i_retry_user_id, v_project_id);
        END IF;

        IF v_actual_role_code IS NULL THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF v_actual_role_code = 40 AND v_request_user_id != i_retry_user_id THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF v_api_stage = 20 AND v_actual_role_code NOT IN (10, 20) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;
        IF v_api_stage = 30 AND v_actual_role_code NOT IN (10, 20, 30) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;

        START TRANSACTION;

            UPDATE `api_execution`
            SET `status`        = 20,
                `retry_count`   = `retry_count` + 1,
                `retry_user_id` = i_retry_user_id,
                `retried_at`    = v_now,
                `updated_at`    = v_now
            WHERE `api_execution_id` = i_api_execution_id
              AND `status` = 50
              AND `is_result_unknown` = 1;

            IF ROW_COUNT() = 0 THEN
                ROLLBACK;
                SELECT 31009 AS RESULT;
                LEAVE transaction_block;
            END IF;

        COMMIT;

        SELECT 0 AS RESULT;
        SELECT ae.`api_execution_id`, ae.`api_id`, ae.`api_name`, ae.`endpoint`, ae.`is_required_approval`, ae.`is_update_execution`,
               ae.`request_user_id`, ae.`approve_user_id`, ae.`status`,
               ae.`request_json`, ae.`response_data`, ae.`reject_reason`, ae.`error_message`,
               ae.`requested_at`, ae.`approved_at`, ae.`executed_at`, ae.`updated_at`,
               v_api_base_url AS api_base_url, v_api_key AS api_key, v_project_id AS project_id,
               v_idempotency_key AS idempotency_key
        FROM `api_execution` ae
        WHERE ae.`api_execution_id` = i_api_execution_id;

    END;

END$

DELIMITER ;
