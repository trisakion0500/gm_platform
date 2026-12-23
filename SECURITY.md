# 보안 (Security)

이 프로젝트는 의존성 보안 취약점을 npm audit / Dependabot으로 상시 점검한다. 대부분은 패치 버전으로 즉시 업데이트하지만, 아래 항목들은 실제 공격 표면에 해당하지 않거나(도달 불가능) 수정 시 더 큰 문제가 생겨 의도적으로 조치하지 않았다.

## 조치하지 않은 알려진 취약점

### `client` — xlsx (SheetJS)

- **내용**: Prototype Pollution, ReDoS (High) — 악성 스프레드시트 파일을 파싱(읽기)할 때 발동. SheetJS가 패치 버전을 npm에는 배포하지 않고 자체 CDN에만 올려 npm 공식 버전엔 수정본이 없음.
- **도달 불가능 이유**: 이 프로젝트에서 `xlsx`는 API 파라미터 그리드 데이터를 `.xlsx`로 내보내는(쓰기 전용) 용도로만 쓰인다. 외부에서 받은 엑셀 파일을 파싱하는 기능이 없어 취약점이 발동하는 코드 경로 자체를 타지 않는다.

### `rag_server` — protobufjs / sharp (`@xenova/transformers` 전이 의존성)

- **내용**: `protobufjs`(코드 인젝션/프로토타입 오염/서비스 거부 다수), `sharp`(libvips/libheif/librsvg 취약점) — 둘 다 로컬 임베딩 라이브러리 `@xenova/transformers`가 내부적으로 쓰는 `onnxruntime-web` 경유 전이 의존성.
- **도달 불가능 이유**: rag_server는 이 라이브러리를 텍스트 임베딩(ONNX 모델 추론)에만 사용한다. `protobufjs`는 번들에 포함된 신뢰된 모델 파일을 역직렬화할 뿐 외부/사용자 입력을 protobuf로 받지 않고, `sharp`는 이미지 처리 경로라 텍스트 임베딩 파이프라인에서 호출되지 않는다.
- **수정 불가 이유**: `npm audit fix --force`가 제안하는 수정은 `@xenova/transformers`를 `1.4.2`로 다운그레이드하는 breaking change이며, 현재 쓰고 있는 멀티링구얼 임베딩 모델(`multilingual-e5-base`) 구성과 호환이 깨진다.
