import { test } from 'node:test';
import assert from 'node:assert/strict';

// crypto.ts가 import하는 env.ts는 모듈 로드 시점에 필수 환경변수(DB_HOST 등)가 없으면 즉시 throw한다.
// 이 테스트는 DB를 전혀 쓰지 않지만 env.ts의 검증은 피할 수 없으므로, 정적 import 대신 동적 import()로
// 지연시켜 더미값을 먼저 채운다 — CI의 typecheck-build job(별도 env 설정이 없는 job)에서도, 로컬에서
// .env 없이 돌려도 항상 성공하게 하기 위함(이미 설정된 값은 덮어쓰지 않아 실제 .env가 있어도 안전).
process.env.DB_HOST ??= '127.0.0.1';
process.env.DB_PORT ??= '3306';
process.env.DB_USER ??= 'test';
process.env.DB_PASSWORD ??= 'test';
process.env.DB_NAME ??= 'test';
process.env.LOG_DB_HOST ??= '127.0.0.1';
process.env.LOG_DB_PORT ??= '3306';
process.env.LOG_DB_USER ??= 'test';
process.env.LOG_DB_PASSWORD ??= 'test';
process.env.LOG_DB_NAME ??= 'test';
process.env.JWT_SECRET ??= 'test';
process.env.CORS_ALLOWED_ORIGINS ??= 'http://localhost';
process.env.ENCRYPTION_KEY ??= '00'.repeat(32);

// 위 env 주입이 끝난 뒤에야 평가되도록 동적 import 대신 require()를 쓴다 — ESM의 top-level await 없이도
// CJS(이 프로젝트의 tsconfig module 설정)에서 그대로 동작하는 가장 단순한 지연 로딩 방법.
const { encrypt, decrypt }: typeof import('./crypto') = require('./crypto');

test('왕복: 암호화한 값을 같은 AAD로 복호화하면 원문이 나온다', () => {
  const plain = '010-1234-5678';
  const cipher = encrypt(plain, 'user.phone_number');
  assert.equal(decrypt(cipher, 'user.phone_number'), plain);
});

test('같은 평문이어도 매 호출마다 암호문이 달라진다(랜덤 IV)', () => {
  const a = encrypt('same-plain-text', 'user.phone_number');
  const b = encrypt('same-plain-text', 'user.phone_number');
  assert.notEqual(a, b);
  assert.equal(decrypt(a, 'user.phone_number'), 'same-plain-text');
  assert.equal(decrypt(b, 'user.phone_number'), 'same-plain-text');
});

test('암호문을 1바이트라도 변조하면 복호화가 실패한다', () => {
  const cipher = encrypt('tamper-me', 'user.phone_number');
  const buf = Buffer.from(cipher.slice(3), 'base64'); // "v2:" 접두어 제거 후 디코드
  buf[buf.length - 1] ^= 0xff; // 암호문의 마지막 바이트(IV/태그 영역 밖) 변조
  const tampered = 'v2:' + buf.toString('base64');
  assert.throws(() => decrypt(tampered, 'user.phone_number'));
});

test('IV를 1바이트 변조하면 복호화가 실패한다', () => {
  const cipher = encrypt('tamper-iv', 'user.phone_number');
  const buf = Buffer.from(cipher.slice(3), 'base64');
  buf[0] ^= 0xff; // IV의 첫 바이트(offset 0~11)
  const tampered = 'v2:' + buf.toString('base64');
  assert.throws(() => decrypt(tampered, 'user.phone_number'));
});

test('인증 태그를 1바이트 변조하면 복호화가 실패한다', () => {
  const cipher = encrypt('tamper-tag', 'user.phone_number');
  const buf = Buffer.from(cipher.slice(3), 'base64');
  buf[12] ^= 0xff; // 태그는 offset 12(IV 12바이트 다음)부터 시작
  const tampered = 'v2:' + buf.toString('base64');
  assert.throws(() => decrypt(tampered, 'user.phone_number'));
});

test('암호화 시점과 다른 AAD(용도)로 복호화하면 실패한다', () => {
  const cipher = encrypt('secret', 'project.api_key:1');
  assert.throws(() => decrypt(cipher, 'project.api_key:2'));
  assert.throws(() => decrypt(cipher, 'user.phone_number'));
});

test('태그가 16바이트보다 짧으면(잘린 값) 복호화가 실패한다', () => {
  const cipher = encrypt('short-tag', 'user.phone_number');
  const buf = Buffer.from(cipher.slice(3), 'base64');
  const truncated = 'v2:' + buf.subarray(0, 12 + 10).toString('base64'); // IV(12) + 태그 10바이트뿐(16바이트 미만)
  assert.throws(() => decrypt(truncated, 'user.phone_number'));
});

test('"v2:" 접두어가 없는 구 포맷(AES-256-CBC) 값은 키/AAD와 무관하게 거부된다', () => {
  // 구 포맷 흉내: IV(16) + 평문 길이만큼의 임의 바이트(접두어 없음)
  const legacyLike = Buffer.alloc(16 + 13, 1).toString('base64');
  assert.throws(() => decrypt(legacyLike, 'user.phone_number'));
});

test('완전히 빈 문자열이나 "v2:"만 있는 값도 복호화가 실패한다', () => {
  assert.throws(() => decrypt('', 'user.phone_number'));
  assert.throws(() => decrypt('v2:', 'user.phone_number'));
});
