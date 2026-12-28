DROP PROCEDURE IF EXISTS SP_GET_API_EXECUTION;
DELIMITER $
CREATE PROCEDURE SP_GET_API_EXECUTION(
    IN  i_api_execution_id  BIGINT,  -- 조회할 실행 이력 ID
    IN  i_caller_role_code  INT,     -- 요청자 역할 코드
    IN  i_caller_user_id    BIGINT   -- 요청자 user_id (OPERATOR 가시성 검사 및 프로젝트 스코핑용)
) COMMENT 'API 실행 이력 상세 조회 - 역할별 가시성 검사, 프로젝트 스코핑'
BEGIN
-- --------------------------------- --
-- 명칭 : SP_GET_API_EXECUTION
-- 작성 : 2026-06-30 trisakion
-- 수정 : 2026-07-17 trisakion - company 단위 스코핑(i_caller_company_id)을 project 단위(user_role)로 좁힘
-- 수정 : 2026-07-17 trisakion - EXISTS 인라인 체크를 FN_HAS_PROJECT_ROLE() 호출로 공용화
-- 수정 : 2026-12-28 trisakion - is_result_unknown/retry_count/retried_at/retry_user_name(조인)과
--        서버가 계산한 is_retryable(SP_RETRY_API_EXECUTION과 동일 조건, 권한 제외)을 추가 — 화면이
--        "다시 보내기" 버튼 노출 여부를 직접 계산하지 않도록 함
-- 내용 : API 실행 이력 상세 조회
--        OPERATOR(40) : 본인 요청 건만 조회 가능 (31009)
--        비SUPER_ADMIN : 대상 project_id에 대한 실제 활성 user_role이 없으면 조회 불가 (20001)
-- --------------------------------- --

    DECLARE v_now              DATETIME DEFAULT NOW();
    DECLARE v_request_user_id  BIGINT;
    DECLARE v_project_id       BIGINT;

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

        SELECT ae.`request_user_id`, a.`project_id`
        INTO   v_request_user_id, v_project_id
        FROM `api_execution` ae
        JOIN `api` a ON a.`api_id` = ae.`api_id`
        WHERE ae.`api_execution_id` = i_api_execution_id;

        IF v_project_id IS NULL THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF i_caller_role_code = 40 AND v_request_user_id != i_caller_user_id THEN
            SELECT 31009 AS RESULT;
            LEAVE transaction_block;
        END IF;

        IF NOT FN_HAS_PROJECT_ROLE(i_caller_role_code, i_caller_user_id, v_project_id) THEN
            SELECT 20001 AS RESULT;
            LEAVE transaction_block;
        END IF;

        SELECT 0 AS RESULT;
        SELECT ae.`api_execution_id`, ae.`api_id`, ae.`api_name`, ae.`endpoint`, ae.`is_required_approval`, ae.`is_update_execution`,
               ae.`request_user_id`, u1.`user_name` AS `request_user_name`, u2.`user_name` AS `approve_user_name`, ae.`status`,
               ae.`request_json`, ae.`response_data`, ae.`reject_reason`, ae.`error_message`,
               ae.`is_result_unknown`, ae.`retry_count`, u3.`user_name` AS `retry_user_name`,
               ae.`requested_at`, ae.`approved_at`, ae.`executed_at`, ae.`retried_at`, ae.`updated_at`,
               IF(ae.`status` = 50 AND ae.`is_result_unknown` = 1 AND ae.`idempotency_key` IS NOT NULL
                  AND ae.`is_update_execution` = 0 AND a.`status` = 1
                  AND v_now <= (COALESCE(ae.`approved_at`, ae.`requested_at`) + INTERVAL 7 DAY),
                  1, 0) AS `is_retryable`
        FROM `api_execution` ae
        JOIN `api` a ON a.`api_id` = ae.`api_id`
        LEFT JOIN `user` u1 ON u1.`user_id` = ae.`request_user_id`
        LEFT JOIN `user` u2 ON u2.`user_id` = ae.`approve_user_id`
        LEFT JOIN `user` u3 ON u3.`user_id` = ae.`retry_user_id`
        WHERE ae.`api_execution_id` = i_api_execution_id;

    END;

END$

DELIMITER ;
