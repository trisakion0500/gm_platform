import { readFileSync } from "fs";
import mysql, { RowDataPacket, SslOptions } from "mysql2/promise";
import { env } from "./env";
import { DBError } from "../types";
import { ERROR_MAP } from "../constants/errors";

/**
 * mysql2 3.27부터 비TLS 접속에서 caching_sha2_password 전체 인증(서버 재기동 뒤 첫 접속 등)에 필요한
 * 서버 공개키 조회가 기본으로 막혀, 항상 TLS로 접속한다. CA를 주면 인증서 체인을 검증하고(호스트명은
 * 보지 않음), CA가 없으면(env.ts가 루프백 호스트만 허용) 암호화만 한다.
 * @author trisakion
 * @param sslCa CA 파일 경로 (빈 문자열이면 루프백 전용 — env.ts의 sslCa() 검증을 통과한 값)
 * @returns mysql2 pool에 넘길 ssl 옵션
 */
function resolveSsl(sslCa: string): SslOptions {
  return sslCa ? { ca: readFileSync(sslCa) } : { rejectUnauthorized: false };
}

const pool = mysql.createPool({
  host: env.db.host,
  port: env.db.port,
  user: env.db.user,
  password: env.db.password,
  database: env.db.name,
  waitForConnections: true,
  connectionLimit: 10,
  queueLimit: 0,
  timezone: "local",
  charset: "utf8mb4",
  ssl: resolveSsl(env.db.sslCa),
});

/**
 * SP를 호출하고 결과셋 튜플을 반환한다.
 * 첫 번째 결과셋은 항상 RESULT 코드 행이며, 이후 결과셋은 데이터 배열로 반환한다.
 * @param sp 호출할 SP 이름
 * @param params SP에 전달할 파라미터 배열
 * @returns [statusRows, dataSets]
 */
export async function callSP(
  sp: string,
  params: unknown[],
): Promise<[RowDataPacket[], RowDataPacket[][]]> {
  const placeholders = params.map(() => "?").join(", ");
  let results;
  try {
    [results] = await pool.query(`CALL ${sp}(${placeholders})`, params);
  } catch (err) {
    throw new DBError(
      ERROR_MAP.DB_ERROR.code,
      `${ERROR_MAP.DB_ERROR.message} [${sp}]`,
      ERROR_MAP.DB_ERROR.httpStatus,
      { cause: err },
    );
  }
  const sets = results as RowDataPacket[][];
  const statusRow = sets[0]?.[0];
  if (statusRow?.RESULT === undefined) {
    throw new DBError(
      ERROR_MAP.DB_ERROR.code,
      `${ERROR_MAP.DB_ERROR.message} [${sp}]: RESULT column missing`,
      ERROR_MAP.DB_ERROR.httpStatus,
    );
  }
  if (statusRow.RESULT === 99) {
    throw new DBError(
      ERROR_MAP.DB_ERROR.code,
      `${ERROR_MAP.DB_ERROR.message} [${sp}]`,
      ERROR_MAP.DB_ERROR.httpStatus,
      { cause: statusRow.ERROR_MESSAGE },
    );
  }
  const dataSets = sets.slice(1).filter((s) => Array.isArray(s));
  return [sets[0] ?? [], dataSets];
}

export default pool;
