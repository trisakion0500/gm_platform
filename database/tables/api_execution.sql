-- ------------------------------------------------------------------------------------------------------------ --
-- 명칭 : api_execution
-- 작성 : 2026.06.17 trisakion
-- 내용 : API 요청 승인 및 실행 관리
--        API 요청, 승인, 반려, 실행 결과를 관리
--        요청 데이터는 JSON 문자열로 저장
--        응답 데이터는 원문 그대로 저장
--        감사 로그(log_audit)는 별도 테이블에서 관리
--        상태 (10:PENDING, 20:승인됨 또는 즉시실행으로 호출 중, 30:REJECTED, 40:SUCCESS, 50:FAILED, 60:CANCELED)
--          20은 두 가지 경우를 모두 뜻한다 — approve_user_id가 NULL이면 "즉시실행으로 외부 호출을 기다리는 중",
--          값이 있으면 "승인을 거쳐 외부 호출을 기다리는 중"이다.
--        상태전이 A: 즉시실행(is_required_approval=0 이거나 호출자 역할이 OPERATOR가 아님) — SP_CREATE_API_EXECUTION이
--          승인 없이 바로 20으로 INSERT(approve_user_id/approved_at은 NULL 유지)한 뒤 외부 호출 → 20 -> (40, 50).
--          10(PENDING)을 아예 거치지 않으므로 승인/반려/취소(전부 10에서만 가능)는 자동으로 적용 대상이 아니다 —
--          즉시실행 건은 취소도 할 수 없다(요청 즉시 외부 호출이 시작되기 때문).
--        상태전이 B: 승인필요(is_required_approval=1, OPERATOR 요청만 해당) — 10(PENDING)으로 INSERT
--          승인: SUPER_ADMIN/DEVELOPER/APPROVER 가 10 -> 20(APPROVED, approve_user_id 기록) → 20 -> (40, 50)
--          반려: SUPER_ADMIN/DEVELOPER/APPROVER 가 10 -> 30 (reject_reason 필수)
--          취소: 요청자 본인만, 10(PENDING) 상태에서만 가능 (승인 이후 20에서는 취소 불가)
--        한계: 20(승인됨 또는 즉시실행 호출 중) 상태로 외부 호출을 기다리는 동안 서버가 죽으면 그 건은 20에
--          영구히 남는다 — 다시 보내기(아래) 대상은 50(FAILED)뿐이라 자동 복구되지 않으므로, 외부 서버가 실제로
--          처리했는지 사람이 직접 확인해야 한다(docs/11_API_SPEC_Part3.md 참고).
--        결과를 모르는 실패(FAILED+is_result_unknown=1) 다시 보내기: 50 -> 20 (SP_RETRY_API_EXECUTION, 재승인 없이
--          같은 idempotency_key로 재호출 - 상세는 docs/11_API_SPEC_Part3.md 참고)
-- ------------------------------------------------------------------------------------------------------------ --
SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS `api_execution`;
CREATE TABLE `api_execution` (
  `api_execution_id`		BIGINT		UNSIGNED	NOT NULL	AUTO_INCREMENT											COMMENT 'API 실행 ID',
  `api_id`					BIGINT		UNSIGNED	NOT NULL															COMMENT 'API ID',
  `api_name`				VARCHAR(200)			NOT NULL															COMMENT '실행 시점 API명',
  `endpoint`				VARCHAR(500)			NOT NULL															COMMENT '실행 시점 서비스 호출 Endpoint',
  `is_required_approval`	TINYINT		UNSIGNED	NOT NULL															COMMENT '실행 시점 승인 필요 여부 스냅샷 (0:즉시실행, 1:승인필요) - api.is_required_approval이 이후 바뀌어도 과거 이력 판정에 영향받지 않도록 저장',
  `is_update_execution`	TINYINT		UNSIGNED	NOT NULL	DEFAULT 0												COMMENT '저장(업데이트) 호출 여부 (0:조회/일반 실행, 1:편집 그리드 저장) - endpoint 컬럼에는 이 값에 따라 api.endpoint 또는 api.update_endpoint 스냅샷이 담김',
  `idempotency_key`		CHAR(36)							DEFAULT NULL											COMMENT '외부 서버 중복 처리 방지용 멱등 키(UUID) - SP_CREATE_API_EXECUTION에서 생성, 컬럼 추가 전 생성된 승인대기 건은 SP_APPROVE_API_EXECUTION이 승인 시점에 채움. 클라이언트 응답에는 노출하지 않음',
  `request_user_id`			BIGINT		UNSIGNED	NOT NULL															COMMENT '요청 사용자 ID',
  `approve_user_id`			BIGINT		UNSIGNED				DEFAULT NULL											COMMENT '승인 사용자 ID',
  `status`					TINYINT		UNSIGNED	NOT NULL	DEFAULT 10												COMMENT '상태 (10:PENDING, 20:승인됨 또는 즉시실행 호출 중, 30:REJECTED, 40:SUCCESS, 50:FAILED, 60:CANCELED)',
  `request_json`			LONGTEXT				NOT NULL															COMMENT '요청 원문(JSON 문자열)',
  `response_data`			LONGTEXT							DEFAULT NULL											COMMENT '응답 원문',
  `reject_reason`			VARCHAR(1000)						DEFAULT NULL											COMMENT '반려 사유',
  `error_message`			VARCHAR(2000)						DEFAULT NULL											COMMENT '실행 오류 메시지',
  `is_result_unknown`		TINYINT		UNSIGNED	NOT NULL	DEFAULT 0												COMMENT 'FAILED(50)가 결과를 확정할 수 없는 실패인지 여부 (0:확실한 실패 또는 성공, 1:타임아웃·무응답·5xx 등으로 결과 모름) - 1일 때만 다시 보내기 후보',
  `retry_count`				INT			UNSIGNED	NOT NULL	DEFAULT 0												COMMENT '다시 보내기(재전송) 횟수',
  `retry_user_id`			BIGINT		UNSIGNED				DEFAULT NULL											COMMENT '마지막으로 다시 보낸 사용자 ID',
  `requested_at`			DATETIME				NOT NULL	DEFAULT CURRENT_TIMESTAMP								COMMENT '요청일시',
  `approved_at`				DATETIME							DEFAULT NULL											COMMENT '승인일시',
  `executed_at`				DATETIME							DEFAULT NULL											COMMENT '실행일시',
  `retried_at`				DATETIME							DEFAULT NULL											COMMENT '마지막 다시 보내기 일시',
  `updated_at`				DATETIME				NOT NULL	DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP	COMMENT '수정일시',
  PRIMARY KEY (`api_execution_id`),
  KEY `ix_api_id` (`api_id`),
  KEY `ix_request_user_id` (`request_user_id`),
  KEY `ix_approve_user_id` (`approve_user_id`),
  KEY `ix_retry_user_id` (`retry_user_id`),
  KEY `ix_status` (`status`),
  KEY `ix_requested_at` (`requested_at`),
  UNIQUE KEY `uq_idempotency_key` (`idempotency_key`),
  CONSTRAINT `fk_api_execution_api` FOREIGN KEY (`api_id`) REFERENCES `api` (`api_id`),
  CONSTRAINT `fk_api_execution_request_user` FOREIGN KEY (`request_user_id`) REFERENCES `user` (`user_id`),
  CONSTRAINT `fk_api_execution_approve_user` FOREIGN KEY (`approve_user_id`) REFERENCES `user` (`user_id`),
  CONSTRAINT `fk_api_execution_retry_user` FOREIGN KEY (`retry_user_id`) REFERENCES `user` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='API 요청 승인 및 실행 관리';
SET FOREIGN_KEY_CHECKS = 1;