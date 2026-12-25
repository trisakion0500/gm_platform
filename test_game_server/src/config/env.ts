import dotenv from "dotenv";

dotenv.config();

const required = ["DB_HOST", "DB_PORT", "DB_USER", "DB_PASSWORD", "DB_NAME"];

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

export const env = {
  port: Number(process.env.PORT ?? 3100),
  db: {
    host: process.env.DB_HOST!,
    port: Number(process.env.DB_PORT),
    user: process.env.DB_USER!,
    password: process.env.DB_PASSWORD!,
    name: process.env.DB_NAME!,
    // TLS CA 인증서 파일 경로. 주면 서버 인증서 체인을 검증한다. 루프백 호스트만 비울 수 있고 그때는 암호화만 한다(로컬·CI)
    sslCa: sslCa("DB_SSL_CA", process.env.DB_HOST!),
  },
  // GM Platform이 발급한 X-API-Key. 미설정 시 apiKeyAuth 미들웨어가 검증을 건너뛴다(하위호환, 로컬 개발용).
  apiKey: process.env.API_KEY || null,
};
