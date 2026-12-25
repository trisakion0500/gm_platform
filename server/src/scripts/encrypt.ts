import { encrypt } from '../utils/crypto';

type Purpose = 'project.api_key' | 'user.phone_number';
const PURPOSES: Purpose[] = ['project.api_key', 'user.phone_number'];

const plainText = process.argv[2];
const purpose = process.argv[3] as Purpose | undefined;
const projectId = process.argv[4];

if (!plainText || !purpose || !PURPOSES.includes(purpose)) {
  console.error('사용법: npm run encrypt -- "암호화할 평문" <project.api_key|user.phone_number> [project_id]');
  process.exit(1);
}

// AAD는 실제 호출부와 반드시 일치해야 복호화가 가능하다 — project.api_key는 project_id별로 묶여있어 빠뜨리면 안 됨
let aad: string = purpose;
if (purpose === 'project.api_key') {
  if (!projectId) {
    console.error('project.api_key는 project_id가 필수입니다: npm run encrypt -- "암호화할 평문" project.api_key <project_id>');
    process.exit(1);
  }
  aad = `project.api_key:${projectId}`;
}

console.log(encrypt(plainText, aad));
