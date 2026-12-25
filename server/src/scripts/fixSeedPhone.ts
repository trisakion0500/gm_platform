import pool from '../config/db';
import { getUser, updateUser } from '../db/user.db';
import { encrypt, decrypt } from '../utils/crypto';

const SEED_USER_IDS = [1, 2, 3, 4];
const SUPER_ADMIN_USER_ID = 1; // 시드 계정 sa(user_id=1) — SP_UPDATE_USER가 요구하는 "실제 호출자 user_id"(role_code 아님)
const DUMMY_PHONE = '000-0000-0000';

/**
 * 시드 계정(user_id 1~4: sa/dev/apv/op)의 phone_number를 복호화 시도하고,
 * 실패하면 더미 값으로 재암호화해 갱신한다. 대상을 시드 4개 계정으로 한정 — 실제 사용자 데이터는 절대 건드리지 않는다.
 * decrypt()는 "v2:"(AES-256-GCM) 접두어가 없는 값은 ENCRYPTION_KEY 일치 여부와 무관하게 항상 실패로
 * 처리한다 — 이 스크립트는 "왜" 실패했는지(키 불일치 vs 구 AES-256-CBC 포맷) 판단하지 않고, 두 경우
 * 모두 동일하게 더미 값으로 재암호화한다. 기존 운영 DB(구 포맷 시드가 이미 들어있는 DB)에서는 이
 * 스크립트 대신 `migrate-encryption`을 먼저 실행해야 한다(docs/03_DEV_SETUP.md 참고) — 빈 DB에서
 * `all_tables.sql` 시드(구 AES-256-CBC 포맷)로 막 기동했을 때만 이 스크립트를 쓴다.
 * @author trisakion
 * @returns void
 */
async function run(): Promise<void> {
  for (const userId of SEED_USER_IDS) {
    const user = await getUser(userId);
    if (!user) {
      console.log(`user_id=${userId} — 사용자 없음, 건너뜀`);
      continue;
    }
    try {
      decrypt(user.phone_number, 'user.phone_number');
      console.log(`user_id=${userId} (${user.login_id}) — 정상 복호화, 변경 없음`);
    } catch {
      await updateUser(userId, null, null, encrypt(DUMMY_PHONE, 'user.phone_number'), null, null, null, SUPER_ADMIN_USER_ID);
      console.log(`user_id=${userId} (${user.login_id}) — 복호화 실패, ${DUMMY_PHONE}로 재암호화하여 초기화`);
    }
  }
}

run()
  .catch((err) => {
    console.error(err);
    process.exitCode = 1;
  })
  .finally(() => pool.end());
