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
 * Claude tool schema에 들어가는 DB 자유 텍스트(파라미터 라벨/설명, code_name)를 한 줄로 접고 길이를 제한한다.
 * 이 값들은 SUPER_ADMIN/DEVELOPER가 입력하지만, 개행/제어문자를 섞어 프롬프트 영역에 다중 줄 지시문을
 * 끼워 넣거나 과도하게 길게 채우는 것까지 막기 위한 방어적 정제다(최종 실행은 execute()가 다시 검증하지만,
 * 화면에 보여주는 초안 생성 단계에서도 선제적으로 좁혀둔다).
 * @author trisakion
 * @param text 원본 텍스트
 * @param maxLength 자를 최대 길이
 * @returns 개행 제거 + 길이 제한된 한 줄 텍스트
 */
function sanitizeForPrompt(text: string, maxLength: number): string {
  return text.replace(/[\r\n\t]+/g, ' ').trim().slice(0, maxLength);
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
    const codeItems = r.code_group_id > 0 ? (itemsByGroup.get(r.code_group_id) ?? []) : null;
    const enumValues = codeItems ? codeItems.map((i) => i.code_value) : null;
    const label = sanitizeForPrompt(r.parameter_label, 80);
    // enum만 주면 Claude가 code_value(예: "3")가 무슨 뜻인지 알 길이 없어 자연어 용어(예: "골드")를 못 매핑한다 —
    // code_name을 description에 사람이 읽는 매핑으로 함께 노출해 모델이 실제 뜻으로 값을 고를 수 있게 한다.
    const enumHint = codeItems && codeItems.length > 0
      ? ` (선택 가능한 값: ${codeItems.map((i) => `${i.code_value}=${sanitizeForPrompt(i.code_name, 30)}`).join(', ')})`
      : '';
    const description = (r.description ? `${label} — ${sanitizeForPrompt(r.description, 200)}` : label) + enumHint;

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

interface SchemaProperty { type?: string; enum?: unknown[]; items?: { enum?: unknown[] } }

/**
 * Claude가 반환한 tool_use input을 스키마(enum allowlist)로 다시 한번 거른다 — tool_choice로 스키마를
 * 강제해도 모델이 허용 목록 밖 값을 만들어낼 가능성을 배제할 수 없다(execute()가 최종 검증을 다시 하지만,
 * 화면에 보여주는 초안 단계에서도 걸러서 사용자가 애초에 틀린 값을 보지 않게 한다).
 * @author trisakion
 * @param input Claude tool_use 블록의 input
 * @param schema buildInputSchema가 만든 input_schema
 * @returns 스키마에 정의된 키만, enum이 있는 필드는 허용값만 남긴 결과
 */
function sanitizeDraft(input: Record<string, unknown>, schema: { properties: Record<string, unknown> }): Record<string, unknown> {
  const result: Record<string, unknown> = {};
  for (const [key, rawValue] of Object.entries(input)) {
    const propSchema = schema.properties[key] as SchemaProperty | undefined;
    if (!propSchema)
      continue;
    if (propSchema.enum) {
      if (propSchema.enum.includes(rawValue))
        result[key] = rawValue;
      continue;
    }
    if (propSchema.type === 'array' && propSchema.items?.enum) {
      if (!Array.isArray(rawValue))
        continue;
      const filtered = rawValue.filter((v) => propSchema.items!.enum!.includes(v));
      if (filtered.length > 0)
        result[key] = filtered;
      continue;
    }
    result[key] = rawValue;
  }
  return result;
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
    return sanitizeDraft(toolUse.input as Record<string, unknown>, inputSchema);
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
