import { Request, Response, NextFunction } from "express";
import logger from "../utils/logger";
import { maskBody } from "../utils/mask";

/**
 * 요청마다 메서드·URL·X-GM-* 실행자 식별 헤더·body(민감 필드 마스킹)·상태코드·소요시간을 로깅하는 미들웨어.
 * X-GM-* 헤더는 GM Platform이 "누가 실행했는지" 추적용으로 보내는 값이라 인증과 무관하며, 이 서버는
 * 값을 그대로 로그에 남길 뿐 검증·활용하지 않는다(docs/01_GM_PLATFORM_GUIDE.md 8.1 참고).
 * @param req Express Request 객체
 * @param res Express Response 객체
 * @param next 다음 미들웨어 함수
 */
export function requestLogger(
  req: Request,
  res: Response,
  next: NextFunction,
): void {
  const start = Date.now();

  const gm = [
    req.headers["x-gm-operator-id"] && `operator=${req.headers["x-gm-operator-id"]}`,
    req.headers["x-gm-approver-id"] && `approver=${req.headers["x-gm-approver-id"]}`,
    req.headers["x-gm-execution-id"] && `execution=${req.headers["x-gm-execution-id"]}`,
  ].filter(Boolean).join(" ");
  const gmStr = gm ? ` ${gm}` : "";
  const body = req.body && Object.keys(req.body).length > 0
    ? ` body=${JSON.stringify(maskBody(req.body))}`
    : "";
  logger.debug(`${req.method} ${req.originalUrl}${gmStr}${body}`);

  res.on("finish", () => {
    const ms = Date.now() - start;
    logger.debug(`${req.method} ${req.originalUrl} ${res.statusCode} - ${ms}ms`);
  });

  next();
}
