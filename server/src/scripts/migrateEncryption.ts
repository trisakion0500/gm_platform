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

const API_KEY_HEX_PATTERN = /^[0-9a-f]{64}$/;
// 제어문자 또는 Buffer.toString('utf8')이 깨진 바이트를 치환할 때 남기는 U+FFFD — 틀린 키/오프셋으로
// 복호화됐을 때 결과가 "그럴듯한 문자열"로 보여도 실제로는 깨진 값일 수 있어, 형식 자체가 아니라
// 내용에 섞인 신호로 이를 감지한다.
const BROKEN_TEXT_PATTERN = /[\x00-\x1F\x7F\uFFFD]/;
const PHONE_NUMBER_MAX_LENGTH = 20; // auth.controller.ts/user.controller.ts와 동일한 제한

/**
 * 구버전 값을 legacyDecrypt()로 복호화만 성공했다고 해서 그 결과가 실제로 믿을 수 있는 평문이라는
 * 보장은 없다(키가 바뀌었거나 다른 컬럼의 암호문이 섞여 들어온 경우, AES-256-CBC는 AAD/인증 태그가
 * 없어 "엉뚱한 평문처럼 보이는 바이트열"로 조용히 복호화될 수 있다) — 그래서 컬럼별 기대 형식까지
 * 한 번 더 확인한다.
 * @param target 마이그레이션 대상 컬럼 정의
 * @param plainText legacyDecrypt()가 반환한 복호화 결과
 * @returns 기대한 형식이면 true
 */
function isValidLegacyPlainText(target: MigrationTarget, plainText: string): boolean {
  if (target.valueColumn === 'api_key')
    return API_KEY_HEX_PATTERN.test(plainText);
  return plainText.length > 0 && plainText.length <= PHONE_NUMBER_MAX_LENGTH && !BROKEN_TEXT_PATTERN.test(plainText);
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
 * 변경 없이 테이블을 스캔해 구버전(AES-256-CBC) 값/이미 v2인 값/NULL(건너뜀)을 분류한다 — 쓰기는
 * 전혀 하지 않는다(dry-run이든 apply든 이 단계는 동일).
 * 구버전 값은 복호화 성공 여부뿐 아니라 isValidLegacyPlainText()로 평문 형식까지 확인하고,
 * v2 값도 겉보기엔 "v2:" 접두어가 있다는 이유만으로 안심하지 않고 실제로 해당 AAD로 복호화해본다 —
 * 둘 다 실패하면 같은 decryptFailures 버킷에 담아(어느 쪽이었는지는 구분하지 않음) 전체 중단시킨다.
 * @author trisakion
 * @param pool DB 커넥션 풀
 * @returns legacyRows(검증까지 통과한 구버전 행) / decryptFailures(복호화·형식 검증 실패 ID 목록) / 분류 건수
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
        try {
          decrypt(value, target.aad(id));
          alreadyV2++;
        } catch {
          // 평문/암호문/키는 절대 로그에 남기지 않는다 — 어떤 행이 실패했는지(테이블+ID)만 기록
          decryptFailures.push({ target: target.table, id });
        }
        continue;
      }

      try {
        const plainText = legacyDecrypt(value);
        if (!isValidLegacyPlainText(target, plainText))
          throw new Error('legacy plaintext failed format check');
        legacyRows.push({ target, id, legacyCipher: value, plainText });
      } catch {
        decryptFailures.push({ target: target.table, id });
      }
    }
  }
  return { legacyRows, decryptFailures, alreadyV2, skippedNull };
}

export interface MigrationReport {
  alreadyV2: number;
  skippedNull: number;
  candidates: number;
  migrated: number;
}

/**
 * user.phone_number / project.api_key를 AES-256-CBC(구버전)에서 AES-256-GCM(v2)으로 마이그레이션한다.
 * apply=false(dry-run)면 분류만 하고 아무것도 쓰지 않는다. 복호화·형식 검증 실패 행이 하나라도 있으면
 * apply 여부와 무관하게 즉시 예외를 던지고 아무것도 바꾸지 않는다.
 * apply=true면 대상 전체를 단 하나의 트랜잭션으로 처리한다 — 행마다 SELECT ... FOR UPDATE로 다시 읽어
 * collectLegacyRows 시점과 같은 값인지 확인하고, UPDATE의 WHERE절에도 그 값을 조건으로 넣어
 * affectedRows가 1이 아니면(collectLegacyRows 이후 트랜잭션을 열기 전 사이에 다른 세션이 값을 바꿨으면)
 * 그 자리에서 즉시 예외를 던져 트랜잭션 전체를 롤백한다 — 서버는 중지된 상태로 돌리는 것을 전제하므로
 * 정상적으로는 발생하지 않아야 하는 방어선이고, 발생하면 "일부만 바뀐" 상태를 만들지 않고 전부 되돌린다
 * (행별로 독립된 트랜잭션을 쓰던 이전 설계는 한 행의 동시 수정이 다른 행까지 막지 못했다 — 이를 막기 위해
 * 전체를 하나의 트랜잭션으로 묶었다). 호출부(main())는 이 예외를 잡아 종료 코드 1로 끝낸다.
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
    throw new Error(`복호화 또는 형식 검증 실패 — 아무것도 변경하지 않았습니다. 대상: ${ids}`);
  }

  const report: MigrationReport = {
    alreadyV2,
    skippedNull,
    candidates: legacyRows.length,
    migrated: 0,
  };

  if (!apply || legacyRows.length === 0)
    return report;

  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();
    for (const row of legacyRows) {
      const [[current]] = await conn.query<RowDataPacket[]>(
        `SELECT \`${row.target.valueColumn}\` AS value, \`updated_at\` AS updated_at FROM \`${row.target.table}\` WHERE \`${row.target.idColumn}\` = ? FOR UPDATE`,
        [row.id],
      );
      if (!current || current.value !== row.legacyCipher)
        throw new Error(`동시 수정 감지 — 전체 롤백 (${row.target.table}:${row.id})`);

      const aad = row.target.aad(row.id);
      const newCipher = encrypt(row.plainText, aad);
      // 저장 전 재검증 — crypto 로직 결함으로 암호문이 틀어지는 경우를 커밋 전에 걸러낸다
      if (decrypt(newCipher, aad) !== row.plainText)
        throw new Error(`Re-encrypt verification mismatch (${row.target.table}:${row.id})`);

      const [result] = await conn.query(
        `UPDATE \`${row.target.table}\` SET \`${row.target.valueColumn}\` = ?, \`updated_at\` = ? WHERE \`${row.target.idColumn}\` = ? AND \`${row.target.valueColumn}\` = ?`,
        [newCipher, current.updated_at, row.id, row.legacyCipher],
      );
      if ((result as { affectedRows: number }).affectedRows !== 1)
        throw new Error(`동시 수정 감지 — 전체 롤백 (${row.target.table}:${row.id})`);

      report.migrated++;
    }
    await conn.commit();
    return report;
  } catch (err) {
    await conn.rollback();
    throw err;
  } finally {
    conn.release();
  }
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
