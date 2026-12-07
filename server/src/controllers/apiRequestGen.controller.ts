import { Request, Response, NextFunction } from 'express';
import * as apiRequestGenService from '../services/apiRequestGen.service';
import { success, fail } from '../utils/response';
import { ERROR_MAP } from '../constants/errors';
import { parsePositiveInt } from '../utils/validation';

// 과도하게 긴 입력이 그대로 유료 Claude API 호출(토큰 비용)로 이어지는 것을 막기 위한 상한
const MAX_TEXT_LENGTH = 2000;

/**
 * POST /apis/:api_id/generate-request — 자연어로 API 실행 요청 파라미터 초안 생성 (전체 역할)
 * 생성 결과는 초안일 뿐이다 — 사용자가 화면에서 확인/수정 후 기존 POST /apis/:api_id/execute로 직접 실행해야 한다.
 * @author trisakion
 * @param req params: { api_id }, body: { natural_language_text }
 * @param res 200 — 생성된 요청 파라미터 초안 (key-value)
 * @param next 오류 전달
 */
export async function generateApiRequest(req: Request, res: Response, next: NextFunction): Promise<void> {
  try {
    const apiId = parsePositiveInt(req.params.api_id);
    if (apiId === null) {
      fail(res, ERROR_MAP.INVALID_FORMAT);
      return;
    }
    const { natural_language_text } = req.body;
    if (!natural_language_text || typeof natural_language_text !== 'string' || natural_language_text.trim().length === 0) {
      fail(res, ERROR_MAP.REQUIRED_MISSING);
      return;
    }
    if (natural_language_text.length > MAX_TEXT_LENGTH) {
      fail(res, ERROR_MAP.INVALID_FORMAT);
      return;
    }
    const draft = await apiRequestGenService.generateApiRequest(
      apiId,
      natural_language_text,
      req.user!.role_code,
      req.user!.user_id,
    );
    success(res, draft);
  } catch (err) {
    next(err);
  }
}
