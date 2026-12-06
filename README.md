# stackpilot

배포와 운영이 처음인 개발자가 Vercel·Supabase·Cloudflare·GitHub를 한 곳에서 이해하고, 설정하고, 운영할 수 있게 해 주는 컨트롤 타워입니다.

- 도메인과 키를 한 페이지에 입력하면 **계획 → 확인 → 적용 → 검증** 순서로 각 서비스에 반영합니다.
- 키나 도메인이 바뀌면 함께 바꿔야 할 곳을 자동으로 찾아 목록으로 보여줍니다.
- 지금 내 서비스가 어떻게 연결돼 있는지 구조도와 단계별 로드맵으로 보여줍니다.

자세한 범위는 [요구사항 정의서](docs/requirements.md)를 참고하세요.

## 현재 상태

1주차 기반 작업 단계입니다. 모노레포, API 계약, DB 스키마, CI가 준비돼 있고, 기능 개발은 2주차부터 시작합니다.

## 구조

```
apps/
  web/          Next.js 프론트엔드
  api/          NestJS API (포트 8080)
packages/
  contracts/    OpenAPI 계약. 웹과 모든 백엔드 구현의 기준
db/
  migrations/   Flyway SQL 마이그레이션. 스키마의 유일한 소유자
  tests/        스키마 제약 테스트
docs/           요구사항, ADR, 데이터 모델, 조사 자료, 트러블슈팅
```

## 로컬 실행

필요한 도구: Node.js 22, pnpm 10, Docker

```bash
pnpm install
docker compose up -d                    # PostgreSQL 실행 + 마이그레이션 적용
cp apps/api/.env.example apps/api/.env
pnpm dev                                # web: http://localhost:3000, api: http://localhost:8080
```

API가 DB에 연결됐는지 확인합니다.

```bash
curl localhost:8080/readyz   # {"status":"ok","checks":{"database":"up"}}
```

## 자주 쓰는 명령

| 명령             | 내용                                              |
| ---------------- | ------------------------------------------------- |
| `pnpm lint`      | 전체 린트(웹 ESLint, API oxlint, OpenAPI Redocly) |
| `pnpm typecheck` | 전체 타입 검사                                    |
| `pnpm test`      | 단위 테스트                                       |
| `pnpm test:e2e`  | API e2e 테스트(DB 없이 실행)                      |
| `pnpm build`     | 전체 빌드. 계약 패키지의 타입 생성 포함           |
| `pnpm format`    | Prettier 포맷                                     |

스키마 제약 테스트는 마이그레이션을 적용한 DB에서 실행합니다.

```bash
psql "postgres://stackpilot:stackpilot@localhost:5432/stackpilot" \
  -v ON_ERROR_STOP=1 -q -f db/tests/schema_constraints.sql
```

## 문서

- [요구사항 정의서](docs/requirements.md)
- [MVP 마일스톤](docs/milestones.md)
- [데이터 모델](docs/data-model.md)
- [공급자 API 조사](docs/research/provider-api-matrix.md)
- ADR
  - [0001 모노레포와 계약 우선 API](docs/adr/0001-monorepo-and-contract-first-api.md)
  - [0002 스키마는 Flyway가 소유한다](docs/adr/0002-flyway-owns-the-schema.md)
  - [0003 비밀값 처리 원칙](docs/adr/0003-secret-handling.md)
- 트러블슈팅
  - [001 DB가 재시작되면 API 프로세스가 죽는 문제](docs/troubleshooting/001-api-crashes-when-database-restarts.md)
