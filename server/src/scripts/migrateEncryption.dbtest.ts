import { test } from 'node:test';
import assert from 'node:assert/strict';
import mysql, { Pool, RowDataPacket } from 'mysql2/promise';
import { createCipheriv, randomBytes } from 'crypto';

// DB가 필요한 마이그레이션 테스트 — npm test(순수 유닛테스트)와 분리된 별도 npm 스크립트(test:migration)로만
// 실행된다. GitHub Actions는 CI=true를 자동으로 주입하지만 개발자의 로컬 .env/셸에는 이 값이 없으므로,
// 이 가드가 로컬 개발 DB를 실수로 건드리는 경로를 원천 차단한다 — CI에서도 DB_NAME(실제 gm_platform)이
// 아니라 아래에서 새로 만드는 전용 스키마(gm_platform_migration_test)에서만 동작한다.
const RUN = process.env.CI === 'true';

if (!RUN) {
  test('마이그레이션 DB 테스트 — CI 전용(로컬에서는 항상 건너뜀, 개발 DB 보호)', { skip: true }, () => {});
} else {
  runSuite();
}

function runSuite(): void {
  // migrateEncryption.ts/crypto.ts는 import 시점에 env.ts의 필수 환경변수 검증을 거친다.
  // server-integration-test CI job은 이미 이 값들을 env로 주지만(ci.yml), 다른 경로로 실행될 가능성을
  // 대비해 비어있을 때만 더미값을 채운다(crypto.test.ts와 동일 패턴).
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

  const TEST_DB = 'gm_platform_migration_test';
  const KEY = Buffer.from(process.env.ENCRYPTION_KEY!, 'hex');

  /** 테스트 픽스처 전용 — 마이그레이션 대상인 구버전(AES-256-CBC) 암호문을 직접 만든다. */
  function legacyEncrypt(plainText: string): string {
    const iv = randomBytes(16);
    const cipher = createCipheriv('aes-256-cbc', KEY, iv);
    const encrypted = Buffer.concat([cipher.update(plainText, 'utf8'), cipher.final()]);
    return Buffer.concat([iv, encrypted]).toString('base64');
  }

  // migrateEncryption.ts의 isValidLegacyPlainText()가 api_key는 64자 hex인지 검사하므로, 픽스처도
  // 실제 project.service.ts issueApiKey()의 randomBytes(32).toString('hex')와 같은 형식으로 맞춘다.
  const VALID_API_KEY_PLAINTEXT = randomBytes(32).toString('hex');

  test('마이그레이션 DB 테스트', async (t) => {
    // db.ts/env.ts는 이 시점(런타임 더미값 주입 이후)에 동적 import해야 required 검증을 통과한다 —
    // resolveSsl()도 함께 가져와 아래 접속들이 server/의 pool과 동일하게 TLS 옵션을 적용하게 한다.
    const { resolveSsl } = await import('../config/db');
    const { env } = await import('../config/env');
    const ssl = resolveSsl(env.db.sslCa);

    // DB_NAME이 아니라 전용 스키마를 새로 만들어 그 안에서만 동작 — 실제 gm_platform/개발 DB는 열지 않는다
    const bootstrap = await mysql.createConnection({
      host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
      user: process.env.DB_USER, password: process.env.DB_PASSWORD, ssl,
    });
    await bootstrap.query(`DROP DATABASE IF EXISTS \`${TEST_DB}\``);
    await bootstrap.query(`CREATE DATABASE \`${TEST_DB}\` CHARACTER SET utf8mb4`);
    await bootstrap.end();

    const pool: Pool = mysql.createPool({
      host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
      user: process.env.DB_USER, password: process.env.DB_PASSWORD, ssl,
      database: TEST_DB, waitForConnections: true, connectionLimit: 5,
    });

    // runMigration()은 user_id/phone_number/updated_at, project_id/api_key/updated_at 컬럼만 SQL로
    // 직접 참조한다 — 실제 스키마의 다른 NOT NULL 컬럼(login_id 등)까지 채울 필요가 없어 최소 스키마로 충분
    await pool.query(
      'CREATE TABLE `user` (`user_id` BIGINT PRIMARY KEY AUTO_INCREMENT, `phone_number` VARCHAR(255) NOT NULL, `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    );
    await pool.query(
      'CREATE TABLE `project` (`project_id` BIGINT PRIMARY KEY AUTO_INCREMENT, `api_key` VARCHAR(255) NULL, `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP)',
    );

    t.after(async () => {
      const conn = await mysql.createConnection({
        host: process.env.DB_HOST, port: Number(process.env.DB_PORT),
        user: process.env.DB_USER, password: process.env.DB_PASSWORD, ssl,
      });
      await conn.query(`DROP DATABASE IF EXISTS \`${TEST_DB}\``);
      await conn.end();
      await pool.end();
    });

    t.beforeEach(async () => {
      await pool.query('TRUNCATE TABLE `user`');
      await pool.query('TRUNCATE TABLE `project`');
    });

    const { encrypt, decrypt } = await import('../utils/crypto');
    const { runMigration } = await import('./migrateEncryption');

    await t.test('옛 값(AES-256-CBC)만 있으면 dry-run은 변경 없이 대상 건수만 센다', async () => {
      const [{ insertId: userId }] = await pool.query<any>(
        'INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-1111-1111')],
      );
      const dryRun = await runMigration(pool, false);
      assert.equal(dryRun.candidates, 1);
      assert.equal(dryRun.migrated, 0);

      const [[row]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [userId]);
      assert.equal(row.phone_number.startsWith('v2:'), false); // dry-run은 실제로 아무것도 바꾸지 않았어야 함
    });

    await t.test('옛 값을 apply하면 v2(AES-256-GCM)로 바뀌고, 평문은 그대로 복호화된다', async () => {
      const plain = '010-2222-2222';
      const [{ insertId: userId }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt(plain)]);

      const result = await runMigration(pool, true);
      assert.equal(result.migrated, 1);

      const [[row]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [userId]);
      assert.equal(row.phone_number.startsWith('v2:'), true);
      assert.equal(decrypt(row.phone_number, 'user.phone_number'), plain);
    });

    await t.test('마이그레이션은 updated_at을 그대로 보존한다', async () => {
      const fixedUpdatedAt = '2020-01-01 00:00:00';
      const [{ insertId: userId }] = await pool.query<any>(
        'INSERT INTO `user` (`phone_number`, `updated_at`) VALUES (?, ?)', [legacyEncrypt('010-2222-3333'), fixedUpdatedAt],
      );

      await runMigration(pool, true);

      const [[row]] = await pool.query<RowDataPacket[]>(
        'SELECT `updated_at` FROM `user` WHERE `user_id` = ?', [userId],
      );
      assert.equal(new Date(row.updated_at).toISOString(), new Date(fixedUpdatedAt).toISOString());
    });

    await t.test('이미 v2인 값은 건너뛴다(alreadyV2로만 집계, 재암호화하지 않음)', async () => {
      const cipher = encrypt('010-3333-3333', 'user.phone_number');
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', [cipher]);

      const result = await runMigration(pool, true);
      assert.equal(result.alreadyV2, 1);
      assert.equal(result.candidates, 0);
      assert.equal(result.migrated, 0);
    });

    await t.test('NULL api_key는 건너뛴다(skippedNull로만 집계)', async () => {
      await pool.query('INSERT INTO `project` (`api_key`) VALUES (NULL)');
      const result = await runMigration(pool, true);
      assert.equal(result.skippedNull, 1);
      assert.equal(result.candidates, 0);
    });

    await t.test('옛 값/v2/NULL이 섞여 있어도 옛 값만 마이그레이션된다', async () => {
      const plainPhone = '010-4444-4444';
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?), (?)', [
        legacyEncrypt(plainPhone),
        encrypt('010-5555-5555', 'user.phone_number'),
      ]);
      const [{ insertId: projectId }] = await pool.query<any>('INSERT INTO `project` (`api_key`) VALUES (?)', [
        legacyEncrypt(VALID_API_KEY_PLAINTEXT),
      ]);
      await pool.query('INSERT INTO `project` (`api_key`) VALUES (NULL)');

      const result = await runMigration(pool, true);
      assert.equal(result.alreadyV2, 1);
      assert.equal(result.skippedNull, 1);
      assert.equal(result.candidates, 2);
      assert.equal(result.migrated, 2);

      const [[projectRow]] = await pool.query<RowDataPacket[]>('SELECT `api_key` FROM `project` WHERE `project_id` = ?', [projectId]);
      assert.equal(decrypt(projectRow.api_key, `project.api_key:${projectId}`), VALID_API_KEY_PLAINTEXT);
    });

    await t.test('복호화는 되지만 api_key 평문이 64자 hex가 아니면(형식 검증 실패) 전부 롤백한다', async () => {
      const [{ insertId: goodId }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-8881-1111')]);
      await pool.query('INSERT INTO `project` (`api_key`) VALUES (?)', [legacyEncrypt('not-64-hex-chars')]);

      await assert.rejects(() => runMigration(pool, true));

      const [[row]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [goodId]);
      assert.equal(row.phone_number.startsWith('v2:'), false); // 다른 테이블의 정상 행도 손대지 않았어야 함
    });

    await t.test('복호화는 되지만 phone_number 평문이 20자를 넘거나 제어문자를 포함하면(형식 검증 실패) 전부 롤백한다', async () => {
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-0000-0000-extra-long')]);
      await assert.rejects(() => runMigration(pool, true));

      await pool.query('TRUNCATE TABLE `user`');
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-0000\x00111')]);
      await assert.rejects(() => runMigration(pool, true));
    });

    await t.test('"v2:" 접두어가 있어도 해당 AAD로 복호화가 안 되면(변조/오염) 복호화 실패와 동일하게 전부 롤백한다', async () => {
      const [{ insertId: goodId }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-8882-2222')]);
      const corruptedV2 = encrypt('010-9999-9999', 'user.phone_number').slice(0, -4) + 'abcd'; // 끝부분 변조로 인증 태그 불일치 유도
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', [corruptedV2]);

      await assert.rejects(() => runMigration(pool, false)); // dry-run도 이 시점에 검증하므로 똑같이 실패해야 한다

      const [[row]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [goodId]);
      assert.equal(row.phone_number.startsWith('v2:'), false);
    });

    await t.test('여러 행 중 중간 행의 UPDATE가 실패하면(동시 수정) 앞서 처리된 행도 전부 옛 값으로 롤백된다', async () => {
      const plainA = '010-1010-1010';
      const plainB = '010-2020-2020';
      const plainC = '010-3030-3030';
      const cipherA = legacyEncrypt(plainA);
      const cipherB = legacyEncrypt(plainB);
      const cipherC = legacyEncrypt(plainC);
      const [{ insertId: idA }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [cipherA]);
      const [{ insertId: idB }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [cipherB]);
      const [{ insertId: idC }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [cipherC]);

      // 타이밍(setImmediate 등)에 기대는 대신, 실제 InnoDB 행 잠금으로 레이스를 결정론적으로 재현한다.
      // 1) blocker가 B행에 FOR UPDATE 잠금만 먼저 쥔다(데이터는 아직 안 바꿈) — runMigration()의
      //    collectLegacyRows()는 잠금 없는 일반 SELECT라 이 시점의 원래 값을 그대로 읽을 수 있다.
      // 2) runMigration()의 트랜잭션이 B행 차례에 도달하면 SELECT ... FOR UPDATE가 blocker의 잠금에
      //    걸려 대기한다. 3) 그 사이 blocker가 B행 값을 바꿔치기하고 커밋 — 잠금 해제 후 runMigration()이
      //    읽는 값은 collectLegacyRows()가 스냅샷한 값과 달라 동시수정으로 감지되고 트랜잭션 전체가
      //    롤백된다. A행이 B보다 먼저 처리돼 커밋 전 상태였더라도 함께 되돌아가야 한다.
      const blocker = await pool.getConnection();
      await blocker.beginTransaction();
      await blocker.query('SELECT * FROM `user` WHERE `user_id` = ? FOR UPDATE', [idB]);

      const migrationPromise = runMigration(pool, true);
      await new Promise((resolve) => setTimeout(resolve, 500)); // collectLegacyRows가 끝나고 runMigration이 B행 잠금 대기에 들어갈 시간을 넉넉히 준다
      await blocker.query('UPDATE `user` SET `phone_number` = ? WHERE `user_id` = ?', [legacyEncrypt('concurrently-changed'), idB]);
      await blocker.commit();
      blocker.release();

      await assert.rejects(migrationPromise);

      const [[rowA]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [idA]);
      const [[rowC]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [idC]);
      assert.equal(rowA.phone_number, cipherA); // 트랜잭션 안에서 B보다 먼저 처리됐어도 전체 롤백으로 옛 값 그대로
      assert.equal(rowC.phone_number, cipherC);
    });

    await t.test('깨진 값(복호화 실패)이 하나라도 있으면 전부 롤백 — dry-run/apply 모두 아무것도 바꾸지 않는다', async () => {
      const [{ insertId: goodId }] = await pool.query<any>('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-6666-6666')]);
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', ['not-a-valid-ciphertext-at-all']);

      await assert.rejects(() => runMigration(pool, false));
      await assert.rejects(() => runMigration(pool, true));

      const [[row]] = await pool.query<RowDataPacket[]>('SELECT `phone_number` FROM `user` WHERE `user_id` = ?', [goodId]);
      assert.equal(row.phone_number.startsWith('v2:'), false); // 정상 행도 손대지 않았어야 함
    });

    await t.test('재실행해도 안전하다(멱등) — 두 번째 실행은 아무것도 바꾸지 않는다', async () => {
      await pool.query('INSERT INTO `user` (`phone_number`) VALUES (?)', [legacyEncrypt('010-7777-7777')]);

      const first = await runMigration(pool, true);
      assert.equal(first.migrated, 1);

      const second = await runMigration(pool, true);
      assert.equal(second.candidates, 0);
      assert.equal(second.migrated, 0);
      assert.equal(second.alreadyV2, 1);
    });
  });
}
