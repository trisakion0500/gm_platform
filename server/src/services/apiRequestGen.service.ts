import fs from 'fs';
import path from 'path';
import Anthropic from '@anthropic-ai/sdk';
import { env } from '../config/env';
import { AppError, APIRequestRow, ActiveCodeItemRow } from '../types';
import { ERROR_MAP } from '../constants/errors';
import * as apiService from './api.service';
import * as codeGroupService from './codeGroup.service';
import logger from '../utils/logger';

/** 모델/프롬프트는 재배포(빌드) 없이 바꿀 수 있도록 코드가 아닌 JSON에서 읽는다 — server/ 기준 상대경로(logs/ 등과 동일 관례). 서버 기동(모듈 최초 로드) 시 한 번만 읽는다. */
interface PromptConfig { model: string; systemPrompt: string; toolDescription: string }
const promptConfig: PromptConfig = JSON.parse(
  fs.readFileSync(path.join(process.cwd(), 'prompts', 'apiRequestGen.json'), 'utf-8'),
);

/**
 * Anthropic 클라이언트를 생성한다. 키 미설정 시 SDK 자체 에러 대신 ERROR_MAP 패턴에 맞는 AppError로 던진다.
 * @author trisakion
 * @returns Anthropic 클라이언트
 */
function getClient(): Anthropic {
  if (!env.anthropic.apiKey) {
    throw new AppError(
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.code,
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.message,
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.httpStatus,
      { cause: new Error('ANTHROPIC_API_KEY not configured') },
    );
  }
  return new Anthropic({ apiKey: env.anthropic.apiKey, timeout: env.anthropic.requestTimeoutMs });
}

/** api_request.parameter_type → JSON Schema 타입/포맷 매핑. 6(JSON)은 object로 취급. */
function schemaTypeFor(parameterType: number): { type: string; format?: string } {
  switch (parameterType) {
    case 1: return { type: 'string' };
    case 2: return { type: 'number' };
    case 3: return { type: 'boolean' };
    case 4: return { type: 'string', format: 'date' };
    case 5: return { type: 'string', format: 'date-time' };
    case 6: return { type: 'object' };
    default: return { type: 'string' };
  }
}

/**
 * api_request 파라미터 목록을 Claude Tool Use용 JSON Schema로 변환한다.
 * code_group_id가 있는 파라미터(SELECT/RADIO/CHECKBOX)는 활성 code_item 값을 enum으로 포함시켜
 * Claude가 존재하지 않는 값을 임의로 만들어내지 못하게 막는다. CHECKBOX(7)는 다중 선택이라 배열(items.enum)로 표현한다.
 * 비활성(status=0) 파라미터는 제외한다 — 실행 화면에서도 보이지 않는 입력을 생성 대상으로 삼을 이유가 없다.
 * @author trisakion
 * @param requests api_request 행 목록 (api.service.getApi가 반환하는 것)
 * @param callerRoleCode 활성 code_item 조회 시 재사용할 요청자 역할 코드
 * @param callerUserId 활성 code_item 조회 시 재사용할 요청자 user_id
 * @returns Anthropic tool의 input_schema
 */
async function buildInputSchema(
  requests: APIRequestRow[],
  callerRoleCode: number,
  callerUserId: number,
): Promise<{ type: 'object'; properties: Record<string, unknown>; required: string[] }> {
  const activeRequests = requests.filter((r) => r.status === 1);
  const codeGroupIds = [...new Set(activeRequests.map((r) => r.code_group_id).filter((id) => id > 0))];
  const itemsByGroup = new Map<number, ActiveCodeItemRow[]>(
    await Promise.all(
      codeGroupIds.map(async (id) => [id, await codeGroupService.getActiveCodeItems(id, callerRoleCode, callerUserId)] as const),
    ),
  );

  const properties: Record<string, unknown> = {};
  const required: string[] = [];
  for (const r of activeRequests) {
    const description = r.description ? `${r.parameter_label} — ${r.description}` : r.parameter_label;
    const enumValues = r.code_group_id > 0 ? (itemsByGroup.get(r.code_group_id) ?? []).map((i) => i.code_value) : null;

    if (r.component_type === 7 && enumValues)
      properties[r.parameter_name] = { type: 'array', items: { type: 'string', enum: enumValues }, description };
    else if (enumValues)
      properties[r.parameter_name] = { type: 'string', enum: enumValues, description };
    else
      properties[r.parameter_name] = { ...schemaTypeFor(r.parameter_type), description };

    if (r.is_required === 1)
      required.push(r.parameter_name);
  }
  return { type: 'object', properties, required };
}

/**
 * 자연어 설명으로부터 API 실행 요청 파라미터(request_json) 초안을 생성한다.
 * Claude가 만든 결과는 초안일 뿐이다 — 사용자가 화면에서 확인/수정 후 기존 실행 버튼(POST /apis/:api_id/execute)으로
 * 직접 실행해야 하며, 그 경로의 필수값·타입·allowlist 검증을 그대로 다시 통과해야 한다(생성 결과를 신뢰하지 않음).
 * @author trisakion
 * @param apiId 대상 API ID (api.service.getApi로 접근 권한까지 함께 검증)
 * @param naturalLanguageText 사용자가 입력한 자연어 설명
 * @param callerRoleCode 요청자 역할 코드 (프로젝트 스코핑 재검증용)
 * @param callerUserId 요청자 user_id (프로젝트 스코핑 재검증용)
 * @returns 생성된 요청 파라미터 초안 (key-value). 생성 대상 활성 파라미터가 없으면 빈 객체.
 */
export async function generateApiRequest(
  apiId: number,
  naturalLanguageText: string,
  callerRoleCode: number,
  callerUserId: number,
): Promise<Record<string, unknown>> {
  const { requests } = await apiService.getApi(apiId, callerRoleCode, callerUserId);
  const inputSchema = await buildInputSchema(requests, callerRoleCode, callerUserId);
  if (Object.keys(inputSchema.properties).length === 0)
    return {};

  try {
    const response = await getClient().messages.create({
      model: promptConfig.model,
      max_tokens: 1024,
      system: promptConfig.systemPrompt,
      messages: [{ role: 'user', content: naturalLanguageText }],
      tools: [{ name: 'generate_api_request', description: promptConfig.toolDescription, input_schema: inputSchema }],
      tool_choice: { type: 'tool', name: 'generate_api_request' },
    });
    const toolUse = response.content.find(
      (block): block is Anthropic.ToolUseBlock => block.type === 'tool_use',
    );
    if (!toolUse)
      throw new Error('Claude response contains no tool_use block');
    return toolUse.input as Record<string, unknown>;
  } catch (err) {
    if (err instanceof AppError)
      throw err;
    // err 객체 자체는 로깅하지 않는다 — SDK 에러가 요청 바디(자연어 원문)를 담고 있을 수 있다. message/stack만 사용.
    logger.error(`Claude API call failed: ${err instanceof Error ? err.message : String(err)}`, err instanceof Error ? err.stack : undefined);
    throw new AppError(
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.code,
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.message,
      ERROR_MAP.LLM_SERVICE_UNAVAILABLE.httpStatus,
      { cause: err },
    );
  }
}
