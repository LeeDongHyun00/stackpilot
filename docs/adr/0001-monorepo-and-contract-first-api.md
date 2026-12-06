# ADR 0001. 모노레포와 계약 우선(contract-first) API

- 상태: 채택
- 날짜: 2026-12-06

## 배경

- 프론트엔드는 Next.js, 백엔드는 NestJS로 시작한다.
- 다만 백엔드를 Spring으로 바꾸더라도 웹, DB, 인프라는 손대지 않아도 되는 구조가 목표다.
- 백엔드 코드에서 API 문서를 뽑아내는 방식(code-first)을 쓰면 계약이 특정 언어와 프레임워크에 묶인다.

## 결정

1. **pnpm workspaces + Turborepo 모노레포**로 구성한다.
   - `apps/web`(Next.js), `apps/api`(NestJS), `packages/contracts`(API 계약)를 한 저장소에서 관리한다.
2. **`packages/contracts/openapi.yaml`이 API의 단일 기준(source of truth)이다.**
   - 웹이 쓰는 TypeScript 타입은 `openapi-typescript`로 생성한다. NestJS 응답 타입도 같은 생성 타입을 쓴다.
   - 스펙은 Redocly로 린트한다. 의도한 예외만 `.redocly.lint-ignore.yaml`에 기록한다.
3. **모든 백엔드 구현이 지키는 운영 규약:**
   - 포트 `8080`
   - `GET /healthz`: 의존성을 확인하지 않는 생존(liveness) 확인
   - `GET /readyz`: 우리 DB만 확인하는 준비(readiness) 확인. 외부 공급자 장애가 인스턴스를 로드밸런서에서 빼지 않도록 의도적으로 제외한다.
   - 설정은 환경변수로만 받는다(`PORT`, `DATABASE_URL`, …).

## 결과

- **장점:** 백엔드를 바꿔도 웹 클라이언트와 계약이 그대로 유지된다. 응답 형태가 바뀌면 컴파일 단계에서 드러난다.
- **단점:** 스펙을 직접 관리해야 한다. 구현이 스펙에서 벗어나는지는 타입만으로 다 잡지 못하므로, API가 늘어나는 시점에 계약 테스트(Schemathesis 등)를 CI에 추가한다.
