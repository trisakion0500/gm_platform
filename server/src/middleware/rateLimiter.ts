import rateLimit from 'express-rate-limit';
import { Request, Response } from 'express';
import { ERROR_MAP } from '../constants/errors';
import { fail } from '../utils/response';
import { env } from '../config/env';
import { redisClient, redisKeys } from '../config/redis';
import { RedisRateLimitStore } from './redisRateLimitStore';

// 클로저 안에서 redisClient(모듈 top-level const)의 null 좁히기가 유지되지 않아 로컬 변수로 한 번 받아둔다.
const client = redisClient;

/**
 * 로그인/회원가입 브루트포스 방지용 리미터. IP당 windowMs 동안 max회.
 * REDIS_ENABLED=true면 Redis 스토어를 써서 인스턴스 간 카운트를 공유하고,
 * false(기본)면 express-rate-limit 기본 인메모리 스토어로 폴백(단일 인스턴스 한정 유효).
 * Redis 스토어는 rate-limit-redis 대신 자체 구현(RedisRateLimitStore)을 쓴다 — rate-limit-redis는
 * 최초 SCRIPT LOAD 실패를 영구 캐싱해 이후 재시도 없이 계속 같은 오류를 내는 결함이 있어 실제로
 * 재현됐다(§ CLAUDE.md).
 * @author trisakion
 */
export const loginLimiter = rateLimit({
  windowMs: env.loginRateLimit.windowMs,
  max: env.loginRateLimit.max,
  standardHeaders: true,
  legacyHeaders: false,
  store: client ? new RedisRateLimitStore(client, redisKeys.rateLimit) : undefined,
  handler: (_req: Request, res: Response) => {
    fail(res, ERROR_MAP.TOO_MANY_REQUESTS);
  },
});

/**
 * POST /apis/:api_id/generate-request(유료 Claude API 호출) 남용 방지 리미터. authenticate 이후에 붙어
 * req.user가 항상 존재하므로, loginLimiter(IP 기준)와 달리 user_id 기준으로 건다 — 사무실 공유 IP 특성상
 * IP 기준으로는 한 사용자의 남용이 동료 전체를 막거나, 반대로 거의 제한이 안 걸리는 문제가 있어서다.
 * @author trisakion
 */
export const generateRequestLimiter = rateLimit({
  windowMs: env.generateRequestRateLimit.windowMs,
  max: env.generateRequestRateLimit.max,
  standardHeaders: true,
  legacyHeaders: false,
  keyGenerator: (req: Request) => String(req.user!.user_id),
  store: client ? new RedisRateLimitStore(client, redisKeys.generateRequestRateLimit) : undefined,
  handler: (_req: Request, res: Response) => {
    fail(res, ERROR_MAP.TOO_MANY_REQUESTS);
  },
});
