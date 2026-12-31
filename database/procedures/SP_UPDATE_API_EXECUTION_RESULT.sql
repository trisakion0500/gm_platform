DROP PROCEDURE IF EXISTS SP_UPDATE_API_EXECUTION_RESULT;
DELIMITER $
CREATE PROCEDURE SP_UPDATE_API_EXECUTION_RESULT(
    IN  i_api_execution_id    BIGINT,        -- 대상 실행 이력 ID
    IN  i_status              TINYINT,       -- 40=SUCCESS, 50=FAILED
    IN  i_response_data       LONGTEXT,      -- 응답 데이터 (실패 시 NULL)
    IN  i_error_message       VARCHAR(2000), -- 에러 메시지 (성공 시 NULL)
    IN  i_is_result_unknown   TINYINT        -- FAILED가 결과를 확정할 수 없는 실패인지 (0:확실한 실패/성공, 1:결과 모름) - 서비스가 오류 종류로 판단해 전달
) COMMENT 'API 실행 결과 반영 - status 10/20→40/50, is_result_unknown 기록, 이미 종결된 건은 31009로 스킵'
BEGIN
-- --------------------------------- --
-- 명칭 : SP_UPDATE_API_EXECUTION_RESULT
-- 작성 : 2026-06-30 trisakion
-- 수정 : 2026-07-29 trisakion - status IN (10,20) 가드 + ROW_COUNT() 체크 추가.
--        즉시실행 대기 중 사용자가 취소(10→60)하면 이 SP가 뒤늦게 도착한 HTTP 응답으로
--        status를 다시 40/50으로 덮어써 CANCELED가 사라지는 레이스가 있었음 — 가드 없이
--        무조건 UPDATE하던 것이 원인.
-- 수정 : 2026-12-28 trisakion - i_is_result_unknown 파라미터 추가, 그대로 컬럼에 저장. 결과를 모르는
--        FAILED(다시 보내기 후보)와 확실한 FAILED/SUCCESS를 구분하는 값으로, 판단 자체는 서비스 레이어
--        (callExternalApi)가 오류 종류로 수행하고 이 SP는 그 결과를 그대로 반영만 한다.
-- 수정 : 2026-12-31 trisakion - SP_CREATE_API_EXECUTION을 고쳐 즉시실행 건이 이제 10을 거치지 않고
--        바로 20으로 INSERT되므로(이 레포 기준 신규 건은 호출 시점에 항상 20), status IN (10,20) 가드의
--        "10" 분기는 이 변경 이전에 이미 10으로 떠 있던 레거시 건이 뒤늦게 응답받는 경우를 위한 하위
--        호환 경로로만 남는다 — 로직은 그대로 두되(배포 시점에 떠 있던 건을 깨뜨리지 않기 위해), 주석만
--        현재 의미에 맞게 갱신.
-- 내용 : HTTP 호출 결과를 api_execution 에 반영
--        status → 40(SUCCESS) 또는 50(FAILED)
--        is_result_unknown, executed_at = NOW() 반영
--        대상 status가 20(APPROVED - 승인 후 실행 또는 즉시실행 호출 중)이 아니면(취소·반려 등으로 이미
--        종결) 갱신하지 않고 31009 반환 — 10도 함께 허용하는 이유는 위 수정 이력 참고(현재 코드가 만드는
--        신규 건은 10 상태로 이 SP까지 도달하지 않는다)
-- 테이블 적용 순서 : api_execution
-- --------------------------------- --

    DECLARE v_now          DATETIME      DEFAULT NOW();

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

        START TRANSACTION;

            UPDATE `api_execution`
            SET `status`             = i_status,
                `response_data`      = i_response_data,
                `error_message`      = i_error_message,
                `is_result_unknown`  = i_is_result_unknown,
                `executed_at`        = v_now,
                `updated_at`         = v_now
            WHERE `api_execution_id` = i_api_execution_id
              AND `status` IN (10, 20);

            IF ROW_COUNT() = 0 THEN
                ROLLBACK;
                SELECT 31009 AS RESULT;
                LEAVE transaction_block;
            END IF;

        COMMIT;

        SELECT 0 AS RESULT;

    END;

END$

DELIMITER ;
