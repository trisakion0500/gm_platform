import { test } from 'node:test';
import assert from 'node:assert/strict';
import mysql from 'mysql2/promise';
import { randomBytes } from 'crypto';

// DB가 필요한 TLS 접속 테스트 — npm test(순수 유닛테스트)와 분리된 별도 npm 스크립트(test:migration)로만
// 실행된다. GitHub Actions는 CI=true를 자동으로 주입하지만 개발자의 로컬 .env/셸에는 이 값이 없으므로,
// 이 가드가 로컬 개발 DB를 실수로 건드리는 경로를 원천 차단한다(migrateEncryption.dbtest.ts와 동일 패턴).
const RUN = process.env.CI === 'true';

if (!RUN) {
  test('DB TLS 접속 테스트 — CI 전용(로컬에서는 항상 건너뜀, 개발 DB 보호)', { skip: true }, () => {});
} else {
  runSuite();
}

function runSuite(): void {
  // env.ts의 필수 환경변수 검증을 통과시키기 위한 더미값 — migrateEncryption.dbtest.ts와 동일 패턴
  process.env.DB_HOST ??= '127.0.0.1';
  process.env.DB_PORT ??= '3306';
  process.env.DB_USER ??= 'root';
  process.env.DB_PASSWORD ??= '';
  process.env.DB_NAME ??= 'gm_platform';
  process.env.LOG_DB_HOST ??= '127.0.0.1';
  process.env.LOG_DB_PORT ??= '3306';
  process.env.LOG_DB_USER ??= 'root';
  process.env.LOG_DB_PASSWORD ??= '';
  process.env.LOG_DB_NAME ??= 'gm_platform_log';
  process.env.JWT_SECRET ??= 'test';
  process.env.CORS_ALLOWED_ORIGINS ??= 'http://localhost';
  process.env.ENCRYPTION_KEY ??= '11'.repeat(32);

  // 랜덤 suffix 전용 계정 — 이 이름으로는 지금까지 아무도 로그인한 적이 없어야(caching_sha2_password
  // 인증 캐시가 비어있어야) 재현 조건이 성립한다. CI의 MySQL health-check(mysqladmin ping)는 DB_USER
  // (보통 root)로만 로그인하므로 이 계정의 캐시까지 채우지 않는다 — 가려지지 않는다.
  const PROBE_USER = `gm_tls_probe_${randomBytes(4).toString('hex')}`;
  const PROBE_PASSWORD = randomBytes(16).toString('hex');

  test('caching_sha2_password 인증 캐시가 빈 계정의 첫 접속 — TLS로만 성공한다', async (t) => {
    const { resolveSsl } = await import('./db');
    const { env } = await import('./env');
    const ssl = resolveSsl(env.db.sslCa);

    const admin = await mysql.createConnection({
      host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
      user: process.env.DB_USER, password: process.env.DB_PASSWORD, ssl,
    });
    await admin.query(`CREATE USER '${PROBE_USER}'@'%' IDENTIFIED WITH caching_sha2_password BY '${PROBE_PASSWORD}'`);
    t.after(async () => {
      await admin.query(`DROP USER IF EXISTS '${PROBE_USER}'@'%'`);
      await admin.end();
    });

    // 사전 조건 확인: 이 환경이 실제로 caching_sha2_password + TLS 지원 조합이 아니면(예: 다른 인증
    // 플러그인), 아래 TLS 접속 성공이 이 PR과 무관하게 우연히 통과하는 가짜 안심이 된다 — 그래서 먼저
    // TLS 없이 접속을 시도해 정확히 이 코드로 실패하는지 확인한다. 인증 자체가 거부돼 서버가 "성공한
    // 전체인증"을 캐시할 일이 없으므로, 이 시도가 다음 TLS 시도의 캐시 상태를 바꾸지 않는다.
    await assert.rejects(
      mysql.createConnection({
        host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
        user: PROBE_USER, password: PROBE_PASSWORD,
      }),
      (err: unknown) => (err as { code?: string }).code === 'PUBLIC_KEY_RETRIEVAL_NOT_ALLOWED',
    );

    // server/의 db.ts와 동일한 TLS 옵션으로 접속하면, 인증 캐시가 비어있는 상태에서도 성공해야 한다.
    const conn = await mysql.createConnection({
      host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
      user: PROBE_USER, password: PROBE_PASSWORD, ssl,
    });
    const [rows] = await conn.query('SELECT 1 AS ok');
    assert.equal((rows as { ok: number }[])[0].ok, 1);
    await conn.end();
  });
}
