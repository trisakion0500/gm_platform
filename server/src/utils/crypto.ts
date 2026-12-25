import { createCipheriv, createDecipheriv, randomBytes } from 'crypto';
import { env } from '../config/env';

const ALGORITHM = 'aes-256-gcm';
const KEY = Buffer.from(env.encryptionKey, 'hex');
const PREFIX = 'v2:';
const IV_LENGTH = 12;
const TAG_LENGTH = 16;

/**
 * 평문을 AES-256-GCM으로 암호화한다. 매 호출마다 랜덤 IV(12byte)를 생성하고, aad(용도 문자열)를
 * 인증 데이터로 묶어 다른 칸(다른 용도·다른 대상)의 암호문을 그대로 옮겨 붙여도 복호화가 실패하게 한다.
 * @author trisakion
 * @param plainText 암호화할 평문
 * @param aad 이 암호문의 용도를 식별하는 문자열(예: "project.api_key:123", "user.phone_number"). 복호화 시 동일한 값을 전달해야 한다
 * @returns `"v2:" + Base64(IV 12byte + 인증 태그 16byte + 암호문)` 형식 문자열
 */
export function encrypt(plainText: string, aad: string): string {
  const iv = randomBytes(IV_LENGTH);
  const cipher = createCipheriv(ALGORITHM, KEY, iv);
  cipher.setAAD(Buffer.from(aad, 'utf8'));
  const encrypted = Buffer.concat([cipher.update(plainText, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return PREFIX + Buffer.concat([iv, tag, encrypted]).toString('base64');
}

/**
 * encrypt()로 암호화된 문자열을 복호화한다. "v2:" 접두어가 없는 값(구 AES-256-CBC 암호문 등)은
 * 형식 자체를 거부한다 — 접두어를 뗀 값으로 검증을 우회하는 경로를 서버 실행 코드에 남기지 않기 위함.
 * aad가 암호화 시점과 다르면(용도가 다르거나 다른 대상의 암호문을 옮겨 붙인 경우) 인증 태그 검증이
 * 실패해 예외가 발생한다. 실패 시 평문·암호문·키는 예외 메시지에 포함하지 않는다.
 * @author trisakion
 * @param cipherText encrypt()가 반환한 문자열
 * @param aad 암호화 시 사용한 것과 동일한 용도 문자열
 * @returns 복호화된 평문
 */
export function decrypt(cipherText: string, aad: string): string {
  if (!cipherText.startsWith(PREFIX))
    throw new Error('Unsupported ciphertext format: missing "v2:" prefix');

  const buf = Buffer.from(cipherText.slice(PREFIX.length), 'base64');
  if (buf.length < IV_LENGTH + TAG_LENGTH)
    throw new Error('Unsupported ciphertext format: too short for IV + auth tag');

  const iv = buf.subarray(0, IV_LENGTH);
  const tag = buf.subarray(IV_LENGTH, IV_LENGTH + TAG_LENGTH);
  const encrypted = buf.subarray(IV_LENGTH + TAG_LENGTH);

  const decipher = createDecipheriv(ALGORITHM, KEY, iv);
  decipher.setAAD(Buffer.from(aad, 'utf8'));
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(encrypted), decipher.final()]).toString('utf8');
}
