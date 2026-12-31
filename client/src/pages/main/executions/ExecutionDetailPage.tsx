import { useEffect, useState } from 'react';
import { Alert, Button, Card, Descriptions, Popconfirm, Spin, Tag } from 'antd';
import { useNavigate, useParams } from 'react-router-dom';
import PageHeader from '../../../components/common/PageHeader';
import { getExecutionStatusMeta } from '../../../constants/apiMeta';
import * as apiExecutionApi from '../../../api/apiExecution.api';
import { getErrorMessage } from '../../../utils/error';
import type { ApiExecutionRow } from '../../../types';

function formatJson(value: unknown): string {
  if (value === undefined || value === null)
    return '-';
  return JSON.stringify(value, null, 2);
}

function ExecutionDetailPage() {
  const { api_execution_id } = useParams();
  const navigate = useNavigate();
  const [execution, setExecution] = useState<ApiExecutionRow | null>(null);
  const [loading, setLoading] = useState(true);
  const [retrying, setRetrying] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  function load(): void {
    setLoading(true);
    apiExecutionApi
      .getApiExecution(Number(api_execution_id))
      .then(setExecution)
      .catch((err: unknown) => {
        setErrorMessage(getErrorMessage(err, '실행 이력 정보를 불러오지 못했습니다.'));
      })
      .finally(() => setLoading(false));
  }

  useEffect(load, [api_execution_id]);

  async function handleRetry(): Promise<void> {
    if (!execution)
      return;
    setRetrying(true);
    try {
      setExecution(await apiExecutionApi.retryApiExecution(execution.api_execution_id));
    } catch (err) {
      setErrorMessage(getErrorMessage(err, '다시 보내기에 실패했습니다.'));
    } finally {
      setRetrying(false);
    }
  }

  if (loading)
    return <Spin />;

  if (errorMessage && !execution) {
    return (
      <>
        <PageHeader title="실행 이력 상세" />
        <Alert type="error" message={errorMessage} showIcon style={{ marginBottom: 16 }} />
        <Button onClick={() => navigate('/executions')}>목록으로</Button>
      </>
    );
  }

  if (!execution)
    return null;

  return (
    <>
      <PageHeader
        title="실행 이력 상세"
        extra={
          <>
            {execution.is_retryable === 1 && (
              <Popconfirm
                title="같은 멱등 키로 다시 보냅니다. 대상 서버가 X-GM-Idempotency-Key를 지원하지 않으면 중복 처리될 수 있습니다."
                onConfirm={handleRetry}
              >
                <Button type="primary" loading={retrying}>같은 요청 다시 보내기</Button>
              </Popconfirm>
            )}
            <Button onClick={() => navigate('/executions')}>목록으로</Button>
          </>
        }
      />
      {errorMessage && (
        <Alert type="error" message={errorMessage} showIcon closable onClose={() => setErrorMessage(null)} style={{ marginBottom: 16 }} />
      )}
      {execution.is_result_unknown === 1 && (
        <Alert
          type="warning"
          showIcon
          style={{ marginBottom: 16 }}
          message="결과를 확인하지 못했습니다. 이미 처리됐을 수 있으니 새로 실행하지 마세요."
          description={
            execution.is_update_execution === 1
              ? '다시 조회해 저장됐는지 확인하세요.'
              : execution.retry_count! > 0
                ? `다시 보내기 ${execution.retry_count}회 시도(마지막: ${execution.retry_user_name ?? '-'}, ${execution.retried_at ?? '-'})`
                : undefined
          }
        />
      )}
      <Descriptions bordered column={2} styles={{ label: { width: 140 } }} style={{ marginBottom: 16 }}>
        <Descriptions.Item label="실행ID">{execution.api_execution_id}</Descriptions.Item>
        <Descriptions.Item label="API명">{execution.api_name}</Descriptions.Item>
        <Descriptions.Item label="엔드포인트">{execution.endpoint}</Descriptions.Item>
        <Descriptions.Item label="상태">
          {(() => {
            const meta = getExecutionStatusMeta(execution.status, execution.approve_user_name);
            return <Tag color={meta.color}>{meta.label}</Tag>;
          })()}
        </Descriptions.Item>
        <Descriptions.Item label="요청자">{execution.request_user_name}</Descriptions.Item>
        <Descriptions.Item label="승인자">{execution.approve_user_name ?? '-'}</Descriptions.Item>
        <Descriptions.Item label="반려/취소 사유">{execution.reject_reason ?? '-'}</Descriptions.Item>
        <Descriptions.Item label="에러 메시지">{execution.error_message ?? '-'}</Descriptions.Item>
        <Descriptions.Item label="요청일시">{execution.requested_at}</Descriptions.Item>
        <Descriptions.Item label="승인일시">{execution.approved_at ?? '-'}</Descriptions.Item>
        <Descriptions.Item label="실행일시">{execution.executed_at ?? '-'}</Descriptions.Item>
      </Descriptions>

      <div style={{ display: 'flex', gap: 16 }}>
        <Card title="요청 파라미터" style={{ flex: 1 }}>
          <pre style={{ margin: 0, whiteSpace: 'pre-wrap', wordBreak: 'break-all' }}>{formatJson(execution.request_json)}</pre>
        </Card>
        <Card title="응답 데이터" style={{ flex: 1 }}>
          <pre style={{ margin: 0, whiteSpace: 'pre-wrap', wordBreak: 'break-all' }}>{formatJson(execution.response_data)}</pre>
        </Card>
      </div>
    </>
  );
}

export default ExecutionDetailPage;
