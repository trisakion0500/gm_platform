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
const fakeDb = {
  updateApiExecutionResult: async (...args: unknown[]) => {
    dbCalls.push(args);
  },
};
require.cache[dbModulePath] = { id: dbModulePath, filename: dbModulePath, loaded: true, exports: fakeDb } as NodeModule;

// axios 패키지의 타입 선언은 CJS 런타임이 module.exports에 직접 병합해주는 post 등의 메서드를
// 네임스페이스 타입에 담지 않는다 — 타입을 억지로 맞추는 대신 require() 기본 반환타입(any)을 쓴다.
const axios = require('axios');
const logger: typeof import('../utils/logger').default = require('../utils/logger').default;
const { callExternalApi }: typeof import('./apiExecution.service') = require('./apiExecution.service');

test('project_id가 null이면 — api_key는 있는데 — 외부 호출 없이 FAILED 처리하고 원인 로그를 남긴다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(1, 'http://example.com/api', {}, 'v2:cipher', null, 10, null);

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[1, 50, null, '서버 내부 오류로 실행하지 못했습니다.']]);
  assert.equal(errorMock.mock.callCount(), 1, '원인을 알 수 있는 에러 로그가 남아야 한다');
  assert.match(String(errorMock.mock.calls[0].arguments[0]), /project_id is missing/);
});

test('project_id가 undefined면(구버전 SP가 컬럼 자체를 반환하지 않는 경우) 마찬가지로 FAILED 처리한다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => {
    throw new Error('should not be called');
  });
  const errorMock = t.mock.method(logger, 'error', () => {});

  await callExternalApi(2, 'http://example.com/api', {}, 'v2:cipher', undefined, 10, null);

  assert.equal(postMock.mock.callCount(), 0, '외부 API 호출이 없어야 한다');
  assert.deepEqual(dbCalls, [[2, 50, null, '서버 내부 오류로 실행하지 못했습니다.']]);
  assert.equal(errorMock.mock.callCount(), 1, '원인을 알 수 있는 에러 로그가 남아야 한다');
});

test('api_key가 없으면(encryptedApiKey=null) project_id가 없어도 정상적으로 외부 호출한다', async (t) => {
  dbCalls.length = 0;
  const postMock = t.mock.method(axios, 'post', async () => ({ data: { result: 0 } }));

  await callExternalApi(3, 'http://example.com/api', {}, null, null, 10, null);

  assert.equal(postMock.mock.callCount(), 1);
  assert.deepEqual(dbCalls[0]?.slice(0, 2), [3, 40]); // SUCCESS
});
