import { createDecipheriv } from 'crypto';
import { Pool, RowDataPacket } from 'mysql2/promise';
import pool from '../config/db';
import { env } from '../config/env';
import { encrypt, decrypt } from '../utils/crypto';

const LEGACY_KEY = Buffer.from(env.encryptionKey, 'hex');

/**
 * 구버전(AES-256-CBC, IV 16byte + 암호문, AAD 없음) 암호문을 복호화한다.
 * 서버 실행 코드(utils/crypto.ts)는 v2(AES-256-GCM)만 읽도록 바뀌었으므로, 이 레거시 복호화 로직은
 * 1회성 마이그레이션 스크립트에만 남겨둔다 — 서버에 CBC 폴백을 두면 "v2:" 접두어를 뗀 값으로
 * decrypt() 검증을 우회하는 경로가 생기기 때문.
 * @author trisakion
 * @param cipherText 구버전 encrypt()가 반환한 Base64 문자열
 * @returns 복호화된 평문
 */
function legacyDecrypt(cipherText: string): string {
  const buf = Buffer.from(cipherText, 'base64');
  const iv = buf.subarray(0, 16);
  const encrypted = buf.subarray(16);
  const decipher = createDecipheriv('aes-256-cbc', LEGACY_KEY, iv);
  return Buffer.concat([decipher.update(encrypted), decipher.final()]).toString('utf8');
}

/**
 * 마이그레이션 대상 하나를 기술한다(테이블/컬럼명은 이 배열에만 고정돼 있는 내부 상수이지 외부
 * 입력이 아니다 — SQL에 그대로 꽂아 넣어도 인젝션 경로가 아니다).
 */
interface MigrationTarget {
  table: 'user' | 'project';
  idColumn: 'user_id' | 'project_id';
  valueColumn: 'phone_number' | 'api_key';
  nullable: boolean; // api_key는 미발급 시 NULL, phone_number는 NOT NULL
  aad: (id: number) => string;
}

const TARGETS: MigrationTarget[] = [
  { table: 'user', idColumn: 'user_id', valueColumn: 'phone_number', nullable: false, aad: () => 'user.phone_number' },
  { table: 'project', idColumn: 'project_id', valueColumn: 'api_key', nullable: true, aad: (id) => `project.api_key:${id}` },
];

interface LegacyRow {
  target: MigrationTarget;
  id: number;
  legacyCipher: string;
  plainText: string;
}

interface CollectResult {
  legacyRows: LegacyRow[];
  decryptFailures: { target: string; id: number }[];
  alreadyV2: number;
  skippedNull: number;
}

/**
 * 변경 없이 테이블을 스캔해 구버전(AES-256-CBC) 값/이미 v2인 값/NULL(건너뜀)을 분류하고,
 * 구버전 값은 전부 복호화를 시도한다 — 쓰기는 전혀 하지 않는다(dry-run이든 apply든 이 단계는 동일).
 * @author trisakion
 * @param pool DB 커넥션 풀
 * @returns legacyRows(복호화까지 성공한 구버전 행) / decryptFailures(복호화 실패 ID 목록) / 분류 건수
 */
async function collectLegacyRows(pool: Pool): Promise<CollectResult> {
  const legacyRows: LegacyRow[] = [];
  const decryptFailures: { target: string; id: number }[] = [];
  let alreadyV2 = 0;
  let skippedNull = 0;

  for (const target of TARGETS) {
    const [rows] = await pool.query<RowDataPacket[]>(
      `SELECT \`${target.idColumn}\` AS id, \`${target.valueColumn}\` AS value FROM \`${target.table}\``,
    );
    for (const r of rows) {
      const id = r.id as number;
      const value = r.value as string | null;

      if (value === null) {
        skippedNull++;
        continue;
      }
      if (value.startsWith('v2:')) {
        alreadyV2++;
        continue;
      }
      try {
        const plainText = legacyDecrypt(value);
        legacyRows.push({ target, id, legacyCipher: value, plainText });
      } catch {
        // 평문/암호문/키는 절대 로그에 남기지 않는다 — 어떤 행이 실패했는지(테이블+ID)만 기록
        decryptFailures.push({ target: target.table, id });
      }
    }
  }
  return { legacyRows, decryptFailures, alreadyV2, skippedNull };
}

/**
 * 구버전 행 하나를 v2(AES-256-GCM)로 재암호화해 저장한다. 트랜잭션 안에서 SELECT ... FOR UPDATE로
 * 다시 읽어 collectLegacyRows 시점과 같은 값인지 확인하고, UPDATE의 WHERE절에도 그 값을 조건으로 넣어
 * affectedRows가 1이 아니면(다른 프로세스가 그 사이 값을 바꿨으면) 롤백한다 — 서버는 중지된 상태로
 * 돌리는 것을 전제하므로 정상적으로는 발생하지 않아야 하는 방어선이다.
 * @author trisakion
 * @param pool DB 커넥션 풀
 * @param row collectLegacyRows가 반환한, 복호화까지 확인된 구버전 행
 * @returns 'migrated'(정상 반영) 또는 'concurrent-skip'(그 사이 값이 바뀌어 건너뜀 — 재실행 필요)
 */
async function migrateRow(pool: Pool, row: LegacyRow): Promise<'migrated' | 'concurrent-skip'> {
  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();

    const [[current]] = await conn.query<RowDataPacket[]>(
      `SELECT \`${row.target.valueColumn}\` AS value, \`updated_at\` AS updated_at FROM \`${row.target.table}\` WHERE \`${row.target.idColumn}\` = ? FOR UPDATE`,
      [row.id],
    );
    if (!current || current.value !== row.legacyCipher) {
      await conn.rollback();
      return 'concurrent-skip';
    }

    const aad = row.target.aad(row.id);
    const newCipher = encrypt(row.plainText, aad);
    // 저장 전 재검증 — crypto 로직 결함으로 암호문이 틀어지는 경우를 커밋 전에 걸러낸다
    if (decrypt(newCipher, aad) !== row.plainText)
      throw new Error(`Re-encrypt verification mismatch (${row.target.table}:${row.id})`);

    const [result] = await conn.query(
      `UPDATE \`${row.target.table}\` SET \`${row.target.valueColumn}\` = ?, \`updated_at\` = ? WHERE \`${row.target.idColumn}\` = ? AND \`${row.target.valueColumn}\` = ?`,
      [newCipher, current.updated_at, row.id, row.legacyCipher],
    );
    if ((result as { affectedRows: number }).affectedRows !== 1) {
      await conn.rollback();
      return 'concurrent-skip';
    }

    await conn.commit();
    return 'migrated';
  } catch (err) {
    await conn.rollback();
    throw err;
  } finally {
    conn.release();
  }
}

export interface MigrationReport {
  alreadyV2: number;
  skippedNull: number;
  candidates: number;
  migrated: number;
  concurrentSkipped: { target: string; id: number }[];
}

/**
 * user.phone_number / project.api_key를 AES-256-CBC(구버전)에서 AES-256-GCM(v2)으로 마이그레이션한다.
 * apply=false(dry-run)면 분류만 하고 아무것도 쓰지 않는다. 복호화 실패 행이 하나라도 있으면 apply 여부와
 * 무관하게 즉시 예외를 던지고 아무것도 바꾸지 않는다 — 부분적으로만 마이그레이션된 상태를 만들지 않기 위함.
 * 이미 v2인 값은 건너뛰므로 여러 번 실행해도 안전하다(멱등).
 * raw SQL을 직접 쓰는 이유: 이 테이블들의 기존 SP(SP_UPDATE_USER/SP_ISSUE_PROJECT_API_KEY 등)는
 * 호출자 권한 재검증·낙관적 동시성 가드(api_base_url 일치 등)·감사로그 기록까지 포함된 "업무 액션"
 * 계약이라, 전체 테이블을 훑는 1회성 암호화 포맷 변환에는 의미가 맞지 않는다(가상의 호출자 user_id를
 * 지어내야 하고, 값이 그대로인데도 매 행 감사로그가 남는다). 이 스크립트는 그 계약 밖에서 동작한다.
 * @author trisakion
 * @param pool DB 커넥션 풀
 * @param apply true면 실제로 UPDATE까지 수행, false(기본)면 분류 결과만 반환
 * @returns 분류/적용 결과 리포트
 */
export async function runMigration(pool: Pool, apply: boolean): Promise<MigrationReport> {
  const { legacyRows, decryptFailures, alreadyV2, skippedNull } = await collectLegacyRows(pool);
  if (decryptFailures.length > 0) {
    const ids = decryptFailures.map((f) => `${f.target}:${f.id}`).join(', ');
    throw new Error(`복호화 실패 — 아무것도 변경하지 않았습니다. 대상: ${ids}`);
  }

  const report: MigrationReport = {
    alreadyV2,
    skippedNull,
    candidates: legacyRows.length,
    migrated: 0,
    concurrentSkipped: [],
  };

  if (!apply)
    return report;

  for (const row of legacyRows) {
    const outcome = await migrateRow(pool, row);
    if (outcome === 'migrated')
      report.migrated++;
    else
      report.concurrentSkipped.push({ target: row.target.table, id: row.id });
  }
  return report;
}

async function main(): Promise<void> {
  const apply = process.argv.includes('--apply');
  const report = await runMigration(pool, apply);

  console.log(`이미 v2: ${report.alreadyV2}건, NULL 건너뜀: ${report.skippedNull}건, 대상: ${report.candidates}건`);
  if (!apply) {
    console.log('dry-run — 실제 변경 없음. 적용하려면: npm run migrate-encryption -- --apply');
    return;
  }
  console.log(`마이그레이션 완료: ${report.migrated}건 변경`);
  if (report.concurrentSkipped.length > 0) {
    console.log(
      `동시 수정으로 건너뜀(재실행 필요): ${report.concurrentSkipped.map((s) => `${s.target}:${s.id}`).join(', ')}`,
    );
  }
}

// 이 모듈은 CLI 진입점이자 server-integration-test CI job에서 import하는 테스트 대상이기도 하다 —
// import 시점에 main()이 실행되지 않도록 require.main 체크로 감싼다(tsx가 CJS로 실행할 때 기준).
if (require.main === module) {
  main()
    .catch((err) => {
      console.error(err instanceof Error ? err.message : err);
      process.exitCode = 1;
    })
    .finally(() => pool.end());
}
