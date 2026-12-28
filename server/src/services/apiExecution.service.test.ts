import { test } from 'node:test';
import assert from 'node:assert/strict';

// apiExecution.service.ts가 import하는 config/db.ts·utils/logger.ts·utils/crypto.ts는 전부 env.ts를
// 거치며 모듈 로드 시점에 필수 환경변수를 요구한다 — crypto.test.ts와 동일한 이유로 require()를 써서
// 아래 더미값 주입이 끝난 뒤에야 평가되게 한다(ESM 정적 import는 이 값들보다 먼저 실행돼버림).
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

// tsx(esbuild)는 우리 자신의 TS 모듈을 CJS로 옮길 때 named export를 live-binding 보존용
// non-configurable getter로 내보낸다(require('axios').post 같은 사전 컴파일된 패키지의
// 평범한 데이터 프로퍼티와 다름) — 그래서 db.updateApiExecutionResult는 t.mock.method/
// Object.defineProperty 둘 다로 재정의가 안 된다(실측: "Cannot redefine property"). 프로덕션
// 코드에 테스트 전용 DI를 끼워넣는 대신, apiExecution.service.ts가 처음 require될 때 그 안의
// `db` 바인딩이 가리킬 모듈 캐시 엔트리 자체를 먼저 가짜 객체로 심어 둔다.
const dbModulePath = require.resolve('../db/apiExecution.db');
const dbCalls: unknown[][] = [];
// 성공 기록(상태=40) 호출이 저장 자체에 실패하는 상황을 재현하기 위한 1회성 스위치 — 함수 참조 자체를
// 교체하지 않고 클로저 변수만 바꾼다(아래 live-binding 주석 참고, 참조 교체는 재현이 불확실함).
let failNextUpdateCall = false;
const fakeDb = {
  updateApiExecutionResult: async (...args: unknown[]) => {
    dbCalls.push(args);
    if (failNextUpdateCall) {
      failNextUpdateCall = false;
      throw new Error('DB connection lost');
    }
  },
};
require.cache[dbModulePath] = { id: dbModulePath, filename: dbModulePath, loaded: true, exports: fakeDb } as NodeModule;

// axios 패키지의 타입 선언은 CJS 런타임이 module.exports에 직접 병합해주는 post 등의 메서드를
// 네임스페이스 타입에 담지 않는다 — 타입을 억지로 맞추는 대신 require() 기본 반환타입(any)을 쓴다.
const axios = require('axios');
const logger: typeof import('../utils/logger').default = require('../utils/logger').default;
const { callExternalApi }: typeof import('./apiExecution.service') = require('./apiExecution.service');

test('project_id가 null이면 — api_key는 있는데 — 외부 호출 없이 FAILED(결과 모름 아님) 처리하고 원인 로그를 남긴다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(1, 'http://example.com/api', {}, 'v2:cipher', null, 10, null, 'key-1');

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[1, 50, null, '서버 내부 오류로 실행하지 못했습니다.', 0]]);
  assert.equal(errorMock.mock.callCount(), 1, '원인을 알 수 있는 에러 로그가 남아야 한다');
  assert.match(String(errorMock.mock.calls[0].arguments[0]), /project_id is missing/);
});

test('project_id가 undefined면(구버전 SP가 컬럼 자체를 반환하지 않는 경우) 마찬가지로 FAILED 처리한다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(2, 'http://example.com/api', {}, 'v2:cipher', undefined, 10, null, 'key-2');

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[2, 50, null, '서버 내부 오류로 실행하지 못했습니다.', 0]]);
  assert.equal(errorMock.mock.callCount(), 1, '원인을 알 수 있는 에러 로그가 남아야 한다');
});

test('idempotency_key가 없으면(구버전 SP 미반환) 외부 호출 없이 FAILED 처리한다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(3, 'http://example.com/api', {}, null, null, 10, null, null);

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[3, 50, null, '서버 내부 오류로 실행하지 못했습니다.', 0]]);
  assert.match(String(errorMock.mock.calls[0].arguments[0]), /idempotency_key is missing/);
});

test('api_key가 없으면(encryptedApiKey=null) project_id가 없어도 정상적으로 외부 호출하고, X-GM-Idempotency-Key 헤더를 싣는다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => ({ data: { result: 0 } }));

  await callExternalApi(4, 'http://example.com/api', {}, null, null, 10, null, 'key-4');

  assert.equal(postMock.mock.callCount(), 1);
  assert.equal(postMock.mock.calls[0].arguments[2]?.headers?.['X-GM-Idempotency-Key'], 'key-4');
  assert.deepEqual(dbCalls[0], [4, 40, JSON.stringify({ result: 0 }), null, 0]); // SUCCESS, is_result_unknown=0
});

test('api_key 복호화 실패는 외부 호출 전 확실한 실패(is_result_unknown=0)로 처리하고, 로그에 암호문을 남기지 않는다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(7, 'http://example.com/api', {}, 'v2:not-decryptable', 10, 10, null, 'key-7');

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[7, 50, null, '서버 내부 오류로 실행하지 못했습니다.', 0]]);
  assert.equal(errorMock.mock.callCount(), 1, '원인을 알 수 있는 에러 로그가 남아야 한다');
  for (const arg of errorMock.mock.calls[0].arguments)
    assert.doesNotMatch(String(arg), /not-decryptable/, '로그에 암호문이 남으면 안 된다');
});

test('api_key 복호화 실패 + 다시 보내기(isRetry=true)는 결과 모름(is_result_unknown=1)으로 처리한다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(8, 'http://example.com/api', {}, 'v2:not-decryptable', 10, 10, null, 'key-8', true);

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[8, 50, null, '서버 내부 오류로 실행하지 못했습니다.', 1]]);
});

test('4xx 응답은 확실한 실패(is_result_unknown=0)로 처리한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => {
    const err: any = new Error('Bad Request');
    err.response = { status: 400, data: { message: '잘못된 요청' } };
    throw err;
  });
  t.mock.method(axios, 'isAxiosError', () => true);
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(5, 'http://example.com/api', {}, null, null, 10, null, 'key-5');

  assert.deepEqual(dbCalls, [[5, 50, null, '잘못된 요청', 0]]);
});

test('HTTP 200인데 result!=0이면 확실한 실패(is_result_unknown=0)로 처리한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => ({ data: { result: 1, message: '비즈니스 실패' } }));

  await callExternalApi(6, 'http://example.com/api', {}, null, null, 10, null, 'key-6');

  assert.deepEqual(dbCalls, [[6, 50, null, '비즈니스 실패', 0]]);
});

test('응답 없음(타임아웃)은 결과 모름(is_result_unknown=1)으로 처리한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => {
    const err: any = new Error('timeout');
    err.code = 'ECONNABORTED';
    throw err;
  });
  t.mock.method(axios, 'isAxiosError', () => true);
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(7, 'http://example.com/api', {}, null, null, 10, null, 'key-7');

  assert.deepEqual(dbCalls, [[7, 50, null, 'Timeout Response', 1]]);
});

test('연결 실패(응답 자체가 없음)도 결과 모름(is_result_unknown=1)으로 처리한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => {
    const err: any = new Error('connect ECONNREFUSED');
    err.code = 'ECONNREFUSED';
    throw err;
  });
  t.mock.method(axios, 'isAxiosError', () => true);
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(8, 'http://example.com/api', {}, null, null, 10, null, 'key-8');

  assert.deepEqual(dbCalls, [[8, 50, null, 'connect ECONNREFUSED', 1]]);
});

test('5xx 응답은 결과 모름(is_result_unknown=1)으로 처리한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => {
    const err: any = new Error('Internal Server Error');
    err.response = { status: 500, data: {} };
    throw err;
  });
  t.mock.method(axios, 'isAxiosError', () => true);
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(9, 'http://example.com/api', {}, null, null, 10, null, 'key-9');

  assert.deepEqual(dbCalls, [[9, 50, null, 'Internal Server Error', 1]]);
});

test('성공 응답을 받았지만 결과 저장(db.updateApiExecutionResult)이 실패하면 결과 모름(1)으로 재기록한다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => ({ data: { result: 0 } }));
  t.mock.method(logger, 'error', () => {});
  failNextUpdateCall = true;

  await callExternalApi(10, 'http://example.com/api', {}, null, null, 10, null, 'key-10');

  assert.equal(dbCalls.length, 2, '성공 기록 시도 1회 + 실패 전환 기록 1회');
  assert.deepEqual(dbCalls[1], [10, 50, null, '외부 호출은 성공했으나 결과 저장에 실패했습니다.', 1]);
});

test('다시 보내기(isRetry=true) 중 4xx를 받아도 결과 모름(1)을 유지한다 — 첫 시도 처리 여부를 여전히 모르기 때문', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => {
    const err: any = new Error('Bad Request');
    err.response = { status: 400, data: { message: '잘못된 요청' } };
    throw err;
  });
  t.mock.method(axios, 'isAxiosError', () => true);
  t.mock.method(logger, 'error', () => {});

  await callExternalApi(11, 'http://example.com/api', {}, null, null, 10, null, 'key-11', true);

  assert.deepEqual(dbCalls, [[11, 50, null, '잘못된 요청', 1]]);
});

test('다시 보내기(isRetry=true)가 성공하면 is_result_unknown=0으로 바뀐다', async (t) => {
  dbCalls.length = 0;
  t.mock.method(axios, 'post', async () => ({ data: { result: 0 } }));

  await callExternalApi(12, 'http://example.com/api', {}, null, null, 10, null, 'key-12', true);

  assert.deepEqual(dbCalls, [[12, 40, JSON.stringify({ result: 0 }), null, 0]]);
});
