import dotenv from "dotenv";
import { parseDurationMs } from "../utils/duration";
dotenv.config();

// jwt.accessExpiresIn과 redis.sessionCacheTtlSeconds 기본값 산출 양쪽에서 쓰여 미리 변수로 뺀다.
const jwtAccessExpiresIn = process.env.JWT_ACCESS_EXPIRES_IN ?? "15m";
const jwtAccessExpiresInSeconds = Math.floor(parseDurationMs(jwtAccessExpiresIn) / 1000);

const required = [
  "DB_HOST",
  "DB_PORT",
  "DB_USER",
  "DB_PASSWORD",
  "DB_NAME",
  "LOG_DB_HOST",
  "LOG_DB_PORT",
  "LOG_DB_USER",
  "LOG_DB_PASSWORD",
  "LOG_DB_NAME",
  "JWT_SECRET",
  "CORS_ALLOWED_ORIGINS",
  "ENCRYPTION_KEY",
];

for (const key of required) {
  if (!process.env[key]) {
    throw new Error(`Missing env var: ${key}`);
  }
}

const LOOPBACK_HOSTS = ["localhost", "127.0.0.1", "::1"];

/**
 * DB TLS CA 경로를 읽는다. mysql2 3.27부터 비TLS 접속에서 caching_sha2_password 전체 인증(서버 재기동
 * 뒤 첫 접속 등)에 필요한 서버 공개키 조회가 기본으로 막혀, db.ts가 항상 TLS로 접속하도록 바뀌었다.
 * 루프백이 아닌 호스트에서 CA를 빠뜨리면 검증 없는 TLS로 조용히 떠 중간자 공격을 막지 못하므로 기동을 막는다.
 * @param name CA 경로 환경 변수 이름
 * @param host DB 호스트
 * @returns CA 경로 (루프백이고 비었으면 빈 문자열)
 */
function sslCa(name: string, host: string): string {
  const ca = process.env[name] ?? "";
  if (!ca && !LOOPBACK_HOSTS.includes(host))
    throw new Error(`환경 변수 ${name}이(가) 설정되지 않았습니다. 루프백이 아닌 DB 호스트(${host})는 TLS CA가 필요합니다.`);
  return ca;
}

// 위 루프에서 required 항목 전체 검증 완료
export const env = {
  nodeEnv: process.env.NODE_ENV ?? 'development',
  nodeAppInstance: process.env.NODE_APP_INSTANCE, // PM2 fork mode가 인스턴스마다 주입하는 값, 없으면 undefined
  port: Number(process.env.PORT ?? 3000), // 좌측이 null 또는 undefined 일 때만
  db: {
    host: process.env.DB_HOST!, // 이 값은 절대 null/undefined가 아님
    port: Number(process.env.DB_PORT),
    user: process.env.DB_USER!, // 이 값은 절대 null/undefined가 아님
    password: process.env.DB_PASSWORD!,
    name: process.env.DB_NAME!, // 이 값은 절대 null/undefined가 아님
    connectionLimit: Number(process.env.DB_CONNECTION_LIMIT ?? 10), // 인스턴스당 풀 크기, 기본 10 (스케일아웃 시 총 커넥션 = 이 값 × 인스턴스 수)
    // 부팅 시 최초 연결 확인을 지수 백오프로 재시도할 최대 누적 시간(ms) — MySQL 컨테이너가 이 서버보다
    // 늦게 뜨는 배포 순서에서도 즉시 종료하지 않고 기다릴 수 있게 한다. 이미 부팅된 이후 런타임 중
    // MySQL 장애는 callSP()가 매 요청 단위로 이미 처리하므로 이 값과 무관하다(app.ts의 connectWithRetry).
    bootRetryMaxMs: Number(process.env.DB_BOOT_RETRY_MAX_MS ?? 60000),
    // TLS CA 인증서 파일 경로. 주면 서버 인증서 체인을 검증한다(호스트명은 보지 않음). 루프백 호스트만 비울 수 있고 그때는 암호화만 한다(로컬·CI)
    sslCa: sslCa("DB_SSL_CA", process.env.DB_HOST!),
  },
  // log_audit 전용 DB — 메인 DB와 같은 VM/인스턴스라는 보장이 없어 완전히 별도인 pool로 관리 (server/src/config/db.ts의 logPool)
  logDb: {
    host: process.env.LOG_DB_HOST!, // 이 값은 절대 null/undefined가 아님
    port: Number(process.env.LOG_DB_PORT),
    user: process.env.LOG_DB_USER!, // 이 값은 절대 null/undefined가 아님
    password: process.env.LOG_DB_PASSWORD!,
    name: process.env.LOG_DB_NAME!, // 이 값은 절대 null/undefined가 아님
    connectionLimit: Number(process.env.LOG_DB_CONNECTION_LIMIT ?? 10),
    sslCa: sslCa("LOG_DB_SSL_CA", process.env.LOG_DB_HOST!),
  },
  jwt: {
    secret: process.env.JWT_SECRET!,
    accessExpiresIn: jwtAccessExpiresIn, // 기본 TTL 15분
    refreshExpiresIn: process.env.JWT_REFRESH_EXPIRES_IN ?? "7d", // 기본 TTL 7일
  },
  encryptionKey: process.env.ENCRYPTION_KEY!, // phone_number 등 AES-256-GCM 암호화 키 (32바이트 hex)
  cors: {
    allowedOrigins: process.env.CORS_ALLOWED_ORIGINS!.split(","),
  },
  log: {
    debugErrors: process.env.LOG_DEBUG_ERRORS === 'true',
  },
  swaggerEnabled: process.env.SWAGGER_ENABLED === 'true',
  apiExecutionTimeoutMs: Number(process.env.API_EXECUTION_TIMEOUT_MS ?? 10000), // 외부 API(S2S) 호출 타임아웃, 기본 10초
  loginRateLimit: {
    windowMs: Number(process.env.LOGIN_RATE_LIMIT_WINDOW_MS ?? 900000), // 기본 15분
    max: Number(process.env.LOGIN_RATE_LIMIT_MAX ?? 10), // 기본 IP당 10회
  },
  // POST /apis/:api_id/generate-request(유료 Claude API 호출) 남용 방지 — IP가 아닌 user_id당 제한(로그인 전 호출 불가능한 라우트라 user_id를 바로 쓸 수 있음)
  generateRequestRateLimit: {
    windowMs: Number(process.env.GENERATE_REQUEST_RATE_LIMIT_WINDOW_MS ?? 900000), // 기본 15분
    max: Number(process.env.GENERATE_REQUEST_RATE_LIMIT_MAX ?? 10), // 기본 user_id당 10회
  },
  sessionCleanupCron: process.env.SESSION_CLEANUP_CRON ?? '0 4 * * *', // 만료 세션 정리 크론 표현식, 기본 매일 새벽 4시
  apiIndexSyncIntervalMs: Number(process.env.API_INDEX_SYNC_INTERVAL_MS ?? 15000), // api_index_sync_queue(아웃박스) 폴링 주기, 기본 15초
  logAuditIndexSyncIntervalMs: Number(process.env.LOG_AUDIT_INDEX_SYNC_INTERVAL_MS ?? 15000), // log_audit_index_sync_queue(아웃박스, RAG Phase 3) 폴링 주기, 기본 15초
  redis: {
    enabled: process.env.REDIS_ENABLED === 'true', // false(기본)면 각 기능이 인메모리/DB로 폴백 — host 값 존재 여부가 아닌 명시적 플래그로 분기
    host: process.env.REDIS_HOST ?? '127.0.0.1',
    port: Number(process.env.REDIS_PORT ?? 6379),
    password: process.env.REDIS_PASSWORD,
    keyPrefix: process.env.REDIS_KEY_PREFIX ?? 'gm:', // 이 프로젝트가 쓰는 모든 Redis 키에 공통으로 붙는 프리픽스
    // Redis 명령 타임아웃(ms) — Redis가 응답 불가 상태(장애 등)일 때 ioredis 기본 재시도(최대 20회, 누적 최대 수십초)를
    // 기다리지 않고 이 시간 안에 실패로 확정시켜, Redis 장애가 API 응답 지연으로 그대로 전이되지 않도록 한다.
    // (과거엔 서버 부팅 시점 rate-limit-redis의 최초 SCRIPT LOAD 호출이 ioredis 커넥션 수립과 경합해 타임아웃되면
    // 그 실패가 Promise로 영구 캐싱돼 로그인이 프로세스 재기동 전까지 계속 500이 되는 문제가 실측으로 확인됐었다 —
    // 이 클래스의 결함 자체는 자체 구현 RedisRateLimitStore(middleware/redisRateLimitStore.ts)로 교체해 제거했지만,
    // 이 타임아웃 값 자체는 세션 캐시·참조 데이터 캐시 등 다른 Redis 호출 전반에 여전히 유효한 방어라 그대로 둔다.
    commandTimeoutMs: Number(process.env.REDIS_COMMAND_TIMEOUT_MS ?? 1000),
    // 세션(jti) 캐시 TTL — generation 불일치로 통상 그 즉시 무효화되지만 만약을 대비한 안전판.
    // Access Token 자체가 JWT_ACCESS_EXPIRES_IN이 지나면 세션 캐시를 보기도 전에 거부되므로,
    // 그보다 짧게 잡아봤자 유효한 토큰인데도 불필요하게 DB를 더 자주 타게 만들 뿐이라 기본값을 여기서 맞춘다.
    sessionCacheTtlSeconds: Number(process.env.SESSION_CACHE_TTL_SECONDS ?? jwtAccessExpiresInSeconds),
    // 세션 generation 카운터 TTL — 무효화 시마다 갱신, 반드시 sessionCacheTtlSeconds보다 커야 함(아래 검증). 기본값은 그 2배.
    sessionGenTtlSeconds: Number(process.env.SESSION_GEN_TTL_SECONDS ?? jwtAccessExpiresInSeconds * 2),
  },
  // rag_server(문서/API 정의/감사로그 자연어 검색) 연동 — mcp_server_dev/pc의 RAG_ENABLED 폴백 패턴과 동일. false(기본)면
  // GET /doc-search·/api-search·/log-audit-search·/internal 라우트(routes/index.ts)와 apiIndexSync/
  // logAuditIndexSync 아웃박스 워커(app.ts)가 전부 등록되지 않는다(SWAGGER_ENABLED 조건부 마운트와 동일 방식).
  rag: {
    enabled: process.env.RAG_ENABLED === 'true',
    baseUrl: process.env.RAG_BASE_URL ?? 'http://127.0.0.1:3200',
    apiKey: process.env.RAG_API_KEY, // rag_server의 RAG_API_KEY와 동일 값. 미설정 시 헤더 없이 호출(로컬 개발용)
  },
  // Claude API(Anthropic) — 자연어→API 실행 요청 생성 기능(POST /apis/:api_id/generate-request)용.
  // required에 넣지 않음 — 이 키가 없어도 다른 기능은 정상 동작해야 하고, 실제 호출 시점(service)에서
  // 미설정이면 그때 에러 처리하는 쪽이 YAGNI(이 기능을 안 쓰는 배포는 서버 기동 자체를 막을 이유가 없음).
  anthropic: {
    apiKey: process.env.ANTHROPIC_API_KEY,
    requestTimeoutMs: Number(process.env.ANTHROPIC_REQUEST_TIMEOUT_MS ?? 15000),
  },
};

// sessionGenTtlSeconds가 sessionCacheTtlSeconds보다 짧거나 같으면, generation 키가 먼저 만료돼
// "예전 값과 우연히 일치"하는 캐시 항목이 살아남을 수 있어 세션 무효화가 뚫리는 구멍이 생긴다.
if (env.redis.sessionGenTtlSeconds <= env.redis.sessionCacheTtlSeconds) {
  throw new Error(
    `SESSION_GEN_TTL_SECONDS(${env.redis.sessionGenTtlSeconds})는 SESSION_CACHE_TTL_SECONDS(${env.redis.sessionCacheTtlSeconds})보다 커야 합니다`,
  );
}
