# 보안 (Security)

이 프로젝트는 의존성 보안 취약점을 npm audit / Dependabot으로 상시 점검한다. 대부분은 패치 버전으로 즉시 업데이트하지만, 아래 항목들은 실제 공격 표면에 해당하지 않거나(도달 불가능) 수정 시 더 큰 문제가 생겨 의도적으로 조치하지 않았다.

## 조치하지 않은 알려진 취약점

### `client` — xlsx (SheetJS)

- **내용**: Prototype Pollution, ReDoS (High) — 악성 스프레드시트 파일을 파싱(읽기)할 때 발동. SheetJS가 패치 버전을 npm에는 배포하지 않고 자체 CDN에만 올려 npm 공식 버전엔 수정본이 없음.
- **도달 불가능 이유**: 이 프로젝트에서 `xlsx`는 API 파라미터 그리드 데이터를 `.xlsx`로 내보내는(쓰기 전용) 용도로만 쓰인다. 외부에서 받은 엑셀 파일을 파싱하는 기능이 없어 취약점이 발동하는 코드 경로 자체를 타지 않는다.

### `rag_server` — protobufjs / sharp (`@xenova/transformers` 전이 의존성)

- **내용**: `protobufjs`(코드 인젝션/프로토타입 오염/서비스 거부 다수) — 로컬 임베딩 라이브러리 `@xenova/transformers`가 쓰는 `onnxruntime-web`의 전이 의존성(`onnx-proto`)을 통해 들어온다. `sharp`(libvips/libheif/librsvg 취약점)는 `onnxruntime-web`을 거치지 않고 `@xenova/transformers`가 직접 의존한다(`npm ls sharp protobufjs`로 확인 가능).
- **도달 불가능 이유**: rag_server는 이 라이브러리를 텍스트 임베딩(ONNX 모델 추론)에만 사용한다. 임베딩 모델은 저장소에 번들되어 있지 않고, 설정(`EMBEDDING_MODEL`)으로 정한 모델을 `@xenova/transformers`가 Hugging Face에서 내려받아 쓴다(`rag_server/src/embedding/embedder.ts`). `protobufjs`는 그렇게 받아온 ONNX 모델 파일을 역직렬화할 뿐 외부/사용자 입력을 protobuf로 받지 않고, `sharp`는 이미지 처리 경로라 텍스트 임베딩 파이프라인에서 호출되지 않는다.
- **수정 불가 이유**: `npm audit fix --force`가 제안하는 수정은 `@xenova/transformers`를 `1.4.2`로 다운그레이드하는 breaking change이며, 현재 쓰고 있는 멀티링구얼 임베딩 모델(`multilingual-e5-base`) 구성과 호환이 깨진다.

### `server` — glob / minimatch (`swagger-jsdoc` 전이 의존성)

- **내용**: `glob`(AbortSignal 취소 우회로 인한 타임아웃 이후 파일시스템 탐색, `includeChildMatches:false` 무시 패턴의 이스케이프 누락으로 인한 하위 항목 노출/형제 항목 숨김, Literal Path Prefix에 대한 `childrenIgnored()` 검사 우회), `minimatch`(ReDoS 가능성, `escape()` 출력이 리터럴 입력과 달라지는 문제) — 둘 다 Swagger(OpenAPI) 스펙을 생성하는 `swagger-jsdoc`이 내부적으로 쓰는 전이 의존성.
- **도달 불가능 이유**: `server/src/config/swagger.ts`가 `swaggerJsdoc()`에 넘기는 `apis` 목록은 글롭 패턴이 아니라 `fs.readdirSync(routesDir)`로 얻은 `routes/` 디렉터리의 실제 파일명을 `path.join()`한 절대 경로 목록이다 — 사용자 입력이나 요청 파라미터가 이 목록에 섞일 경로가 없고, 이 과정 전체가 서버 부팅 시점(`SWAGGER_ENABLED=true`일 때 `app.ts`가 1회 `require`)에만 실행돼 런타임 요청과 무관하다.
- **수정 불가 이유**: `npm audit`가 제안하는 수정은 `swagger-jsdoc`을 현재 버전(`6.3.0`, 2026-05 배포)보다 오래된 `6.2.8`(2023-01 배포)로 되돌리는 것이다. 이 버전이 안전해 보이는 이유는 glob 취약점을 실제로 고쳐서가 아니라, `glob@7.1.6`(2023년 당시 버전)을 그대로 고정해 써서 우연히 이번 취약점의 영향 범위(`glob >=9.0.0 <=15.0.13`, `minimatch >=7.0.0 <=11.0.7`)를 벗어나기 때문이다. 공격 표면 자체가 없는 상태에서 3년 전 버전으로 되돌릴 이유가 없어 조치하지 않았다.
