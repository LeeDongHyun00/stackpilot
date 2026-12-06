# 공급자 API 조사 (1주차)

- 조사일: 2026-12-06
- 방법: 공식 문서만 확인했다. 공식 문서로 확인하지 못한 내용은 **미검증**으로 표시한다.
- 목적: 요구사항 ④ 원페이지 설정과 ⑤ 영향 분석에서 무엇을 자동화할 수 있는지 확정한다.

## 설계에 반영한 사실

1. **Vercel Integration 토큰은 1시간짜리이고 refresh token이 없다.**
   - 설치 ID와 우리 앱 자격 증명으로 필요할 때마다 발급받는다.
   - 따라서 사용자별 토큰을 저장하지 않는다(ADR 0003, `auth_type = 'app_installation'`).
2. **Vercel의 Secret 환경변수는 다시 읽을 수 없다.**
   - 이런 위치는 stackpilot가 쓴 시점의 지문만 기록한다(`fingerprint_source = 'written'`).
3. **Vercel DNS 값은 프로젝트마다 다르다.**
   - 고정값을 쓰지 않고 `GET /v6/domains/{domain}/config`가 추천하는 값을 읽어 계획에 넣는다.
4. **환경변수를 바꾼 뒤에는 Git 소스로 새 배포를 만든다.**
   - 기존 배포를 재배포(`deploymentId`)하면 원래 환경변수가 유지된다고 문서에 나와 있다. 그래서 `gitSource`로 새 배포를 만드는 방식을 쓴다.
5. **Cloudflare 레코드는 DNS 전용(회색 구름)으로 만든다.**
   - Vercel이 앞단 프록시를 권장하지 않는다. SSL "Flexible"과 함께 쓰면 리다이렉트 루프가 생긴다.
6. **GitHub는 실패한 웹훅을 자동으로 재전송하지 않는다.**
   - 수신 기록 테이블과 재처리 작업이 필요하다(2주차).
7. **Vercel Hobby 플랜은 하루 배포가 100회로 제한된다.**
   - 여러 환경변수 변경은 한 번의 배포로 묶는다.
8. **Supabase 키는 API로 원문까지 조회할 수 있다(`?reveal=true`).**
   - 사용자가 키를 복사해 붙여 넣을 필요가 없다.
   - 조회한 값은 적용할 때만 메모리에서 쓰고 저장하지 않는다(ADR 0003).
9. **Supabase에는 키 교체 전용 API가 없다.**
   - 새 키 생성 → 사용처 교체 → 재배포·검증 → 기존 키 삭제 순서의 다단계 계획으로 무중단 교체한다.
   - 레거시 키(`anon`, `service_role`)는 2027년 초 지원 종료 예정이다. 새 키(publishable, secret)로 옮기는 시나리오를 함께 제공한다.
10. **Supabase Redirect URL 목록(`uri_allow_list`)은 문자열 하나를 통째로 바꾼다.**
    - 읽고 고쳐서 다시 쓰는 사이에 다른 변경이 끼면 덮어쓸 수 있다.
    - 적용 직전에 현재 값을 다시 읽어, 계획 시점의 값(`change_steps.before_state`)과 다르면 중단한다(낙관적 동시성 제어).
11. **Supabase 무료 프로젝트 일시정지는 API로 미리 알 수 없다.**
    - 정지된 뒤에 `INACTIVE` 상태로만 확인할 수 있다. 그래서 "위험 예측" 대신 "정지 즉시 감지 + 복구 계획"으로 바꿨다.
    - 사용량도 DB 크기만 조회할 수 있어서, MVP의 한도 알림은 DB 크기로 한정한다.
12. **Supabase API 레이트 리밋(엔드포인트당 분당 120회)은 OAuth 앱 하나를 쓰는 모든 사용자가 공유한다.**
    - 큐 워커에 공급자·엔드포인트별 호출량 제어를 둔다.
13. **Google 검색 등록은 끝까지 자동화할 수 있다.**
    - 순서: 소유 확인 토큰 발급 → Cloudflare에 TXT 레코드 생성 → 검증 → Search Console 사이트 추가 → 사이트맵 제출
14. **API가 없는 작업은 PR이나 안내로 처리한다.**
    - Google OAuth 리디렉션 URI, 네이버 서치어드바이저, 카카오 미리보기 캐시가 해당한다.
    - 네이버 소유 확인 메타 태그는 PR로 추가한다.

## Vercel

| 기능                         | 지원            | 엔드포인트와 권한                                                                                                                                                   | 비고                                                                                                                                                         |
| ---------------------------- | --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 인증                         | 예              | Integration(OAuth2). 최초 코드 교환 후 `POST /v2/oauth/access_token`에 `grant_type=client_credentials`와 `installation_id`로 1시간 토큰 발급                        | 사용자가 전체 또는 선택한 프로젝트만 허용 가능. **Vercel의 연동 승인 필요**. 개인 토큰(PAT)은 계정·팀·프로젝트 범위로 만들 수 있으나 사용자가 붙여 넣어야 함 |
| 프로젝트·연결 저장소 조회    | 예              | `GET /v10/projects`, `GET /v9/projects/{id}` → `link.repoId` 등                                                                                                     | `project` 읽기 권한                                                                                                                                          |
| 환경변수 조회·생성·수정·삭제 | 예(읽기는 일부) | `GET /v10/projects/{id}/env`, `POST /v10/projects/{id}/env?upsert=true`, `PATCH`·`DELETE /v9/projects/{id}/env/{envId}`                                             | `global-project-env-vars` 권한이 필요함. 일반 `project-env-vars`는 연동이 만든 변수만 다룸. Secret 값은 읽을 수 없음. 변경 사항은 새 배포에만 반영됨         |
| 도메인 추가·검증·제거        | 예              | `POST /v10/projects/{id}/domains`, `GET /v6/domains/{domain}/config`, `POST /v9/projects/{id}/domains/{domain}/verify`, `DELETE /v9/projects/{id}/domains/{domain}` | www→apex 리다이렉트는 `redirect` 필드로 설정. 최근 프로덕션 배포가 실패한 상태면 도메인 추가가 실패함                                                        |
| 배포                         | 예              | `POST /v13/deployments`, `gitSource: { type: "github", repoId, ref }`, `target: "production"`                                                                       | `deployment` 쓰기 권한                                                                                                                                       |
| 배포 이벤트 웹훅             | 예              | 연동 웹훅. `x-vercel-signature` = 원문 본문의 HMAC-**SHA1**                                                                                                         | 계정 웹훅은 Pro 이상. 응답 제한 30초, 실패 시 최대 24시간 재시도                                                                                             |
| 레이트 리밋                  | —               | 환경변수 쓰기 분당 120회, 도메인 변경 분당 100회, 배포는 Hobby 기준 하루 100회                                                                                      | 429 응답 시 `Retry-After` 헤더를 따름                                                                                                                        |

출처:

- https://vercel.com/docs/integrations/create-integration/vercel-api-integrations
- https://vercel.com/docs/environment-variables/sensitive-environment-variables
- https://vercel.com/docs/domains/working-with-domains/add-a-domain
- https://vercel.com/docs/rest-api/deployments/create-a-new-deployment
- https://vercel.com/docs/webhooks/webhooks-api
- https://vercel.com/kb/guide/can-i-use-a-proxy-on-top-of-my-vercel-deployment
- https://vercel.com/docs/limits

## Cloudflare

| 기능               | 지원 | 엔드포인트와 권한                                                                                                              | 비고                                                                                                                                    |
| ------------------ | ---- | ------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------- |
| 인증               | 예   | API 토큰: 특정 존 하나에 Zone Read와 DNS Edit만 부여. OAuth(2026년 6월 도입): Authorization Code + PKCE                        | OAuth 클라이언트를 공개로 전환하려면 TXT 도메인 검증이 필요하고, 전환은 되돌릴 수 없음. **MVP는 API 토큰을 쓰고 OAuth는 이후에 검토함** |
| 토큰 생성 안내     | 일부 | 권한을 미리 채운 토큰 생성 링크(`permissionGroupKeys` 쿼리)                                                                    | 사용자가 직접 생성 버튼을 누르고 토큰을 붙여 넣어야 함                                                                                  |
| 존·DNS 레코드 관리 | 예   | `GET /zones?name=`, `GET`·`POST /zones/{zone_id}/dns_records`, `PATCH`·`DELETE …/dns_records/{id}`, `POST …/dns_records/batch` | Vercel을 가리키는 레코드는 `proxied: false`로 만듦                                                                                      |
| 레이트 리밋        | —    | 토큰당 5분에 1,200회                                                                                                           | 초과하면 5분 동안 모든 호출이 차단됨                                                                                                    |

출처:

- https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/
- https://developers.cloudflare.com/fundamentals/api/how-to/account-owned-token-template/
- https://developers.cloudflare.com/dns/proxy-status/
- https://developers.cloudflare.com/fundamentals/api/reference/limits/

## GitHub

| 기능              | 지원 | 엔드포인트와 권한                                                                                                             | 비고                                                                                            |
| ----------------- | ---- | ----------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| 인증              | 예   | GitHub App. 로그인은 사용자 토큰(8시간, refresh 6개월), 작업은 설치 토큰(1시간, `POST /app/installations/{id}/access_tokens`) | 설치할 때 사용자가 저장소를 선택할 수 있음. 요청 헤더는 `X-GitHub-Api-Version: 2026-03-10`      |
| 코드 스캔·PR 생성 | 예   | Contents(읽기, 브랜치·커밋에는 쓰기), Pull requests(쓰기)                                                                     | `.github/workflows`를 고치려면 Workflows 쓰기 권한이 추가로 필요함                              |
| Actions 시크릿    | 예   | `GET /repos/{o}/{r}/actions/secrets`(이름만), `GET …/public-key`, `PUT …/actions/secrets/{name}`                              | libsodium sealed box로 암호화해 전송. 값은 읽을 수 없음                                         |
| 웹훅              | 예   | `X-Hub-Signature-256` = `sha256=` + HMAC-SHA256                                                                               | 10초 안에 응답해야 함. 실패한 전달은 자동 재전송되지 않으며, 3일 안에 직접 재전송을 요청해야 함 |
| 레이트 리밋       | —    | 설치 토큰 시간당 5,000~12,500회, 콘텐츠 생성 분당 80회                                                                        | —                                                                                               |

출처:

- https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/differences-between-github-apps-and-oauth-apps
- https://docs.github.com/en/rest/actions/secrets
- https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries
- https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api

## Supabase (Management API)

| 기능                    | 지원       | 엔드포인트와 권한                                                                                                                   | 비고                                                                                                                                                              |
| ----------------------- | ---------- | ----------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 인증                    | 예(베타)   | OAuth2 + PKCE: `GET /v1/oauth/authorize`, `POST /v1/oauth/token`, `POST /v1/oauth/revoke`                                           | 사용자가 조직 하나를 골라 허용함. 권한은 앱에 고정된 세분화 범위(`projects:read`, `auth:write`, `secrets:read` 등). 액세스 토큰이 만료되면 refresh token으로 갱신 |
| 조직·프로젝트·상태 조회 | 예         | `GET /v1/organizations`, `GET /v1/projects`, `GET /v1/projects/{ref}` → `status`                                                    | `INACTIVE`는 일시정지 상태                                                                                                                                        |
| 일시정지 복구           | 예         | `POST /v1/projects/{ref}/restore` (`projects:write`)                                                                                | 플랜이 허용하지 않거나 미납이면 402                                                                                                                               |
| API 키 조회·생성·삭제   | 예         | `GET /v1/projects/{ref}/api-keys?reveal=true`, `POST …/api-keys`, `PATCH`·`DELETE …/api-keys/{id}` (`secrets:read`·`secrets:write`) | 교체 전용 API 없음. 프로젝트 URL은 응답에 없고, 커스텀 도메인이 없으면 `https://<ref>.supabase.co`                                                                |
| Auth 설정               | 예         | `GET`·`PATCH /v1/projects/{ref}/config/auth` (`auth:read`·`auth:write`)                                                             | `site_url`, `uri_allow_list`(쉼표로 구분한 문자열 하나), `external_google_enabled`, `external_google_client_id`, `external_google_secret`                         |
| Edge Function 시크릿    | 예         | `GET`·`POST`·`DELETE /v1/projects/{ref}/secrets`                                                                                    | 목록은 원문 대신 다이제스트를 반환. `SUPABASE_`로 시작하는 이름은 쓸 수 없음. 재배포 없이 반영됨                                                                  |
| 보안 점검(RLS)          | 예(실험적) | `GET /v1/projects/{ref}/advisors/security` (`database:read`)                                                                        | RLS가 꺼진 테이블(`rls_disabled_in_public`) 등을 점검                                                                                                             |
| SQL 조회                | 예(베타)   | `POST /v1/projects/{ref}/database/query/read-only` (`database:read`)                                                                | 스키마 이름을 붙여서 써야 함                                                                                                                                      |
| 사용량                  | 일부       | 플랜 한도 대비 사용량 API 없음. DB 크기는 SQL `pg_database_size()`로 조회                                                           | 무료 플랜 한도: DB 500MB, 전송량 5GB, MAU 5만                                                                                                                     |
| 플랫폼 웹훅             | 일부       | `POST /v2/projects/{ref}/webhooks/endpoints`                                                                                        | 사전 신청한 조직만 쓸 수 있음. 일시정지 전 경고 이벤트는 없음                                                                                                     |
| 레이트 리밋             | —          | 엔드포인트당 분당 120회                                                                                                             | OAuth 앱 하나의 한도를 모든 사용자가 공유                                                                                                                         |

무료 플랜 일시정지 정책: DB 활동이 7일간 적으면 정지되며, Supabase가 약 1주 전에 메일로 경고한다. 정지 후 1년 안에는 복구할 수 있다.

출처:

- https://supabase.com/docs/guides/integrations/build-a-supabase-oauth-integration
- https://supabase.com/docs/reference/api/v1-restore-a-project
- https://supabase.com/docs/guides/getting-started/api-keys
- https://supabase.com/docs/guides/auth/social-login/auth-google
- https://supabase.com/docs/reference/api/v1-bulk-create-secrets
- https://supabase.com/docs/reference/api/v1-run-a-query
- https://supabase.com/docs/guides/platform/free-project-pausing
- https://supabase.com/docs/guides/platform/webhooks
- https://supabase.com/docs/reference/api/introduction

## Google

| 기능                              | 지원   | 엔드포인트와 권한                                                                                                                      | 비고                                                                                       |
| --------------------------------- | ------ | -------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| 사이트 소유 확인                  | 예     | `POST /siteVerification/v1/token`(DNS_TXT 방식) → TXT 레코드 생성 → `POST /siteVerification/v1/webResource?verificationMethod=DNS_TXT` | 로그인한 Google 계정에만 소유권이 생김. Google이 다시 확인하므로 TXT 레코드를 지우면 안 됨 |
| Search Console 등록·사이트맵 제출 | 예     | `PUT /webmasters/v3/sites/{siteUrl}`, `PUT …/sitemaps/{feedpath}` (`webmasters` 범위)                                                  | 소유 확인을 먼저 해야 사이트맵을 제출할 수 있음                                            |
| OAuth 리디렉션 URI 수정           | 아니오 | 공개 API 없음                                                                                                                          | Cloud Console에서 직접 수정해야 함 → 체크리스트로 안내                                     |
| PageSpeed Insights                | 예     | `GET /pagespeedonline/v5/runPagespeed`                                                                                                 | API 키는 선택이지만 자동화에는 권장                                                        |

출처:

- https://developers.google.com/site-verification/v1/getting_started
- https://developers.google.com/webmaster-tools/v1/sitemaps/submit
- https://support.google.com/cloud/answer/15549257
- https://developers.google.com/speed/docs/insights/v5/get-started

## 네이버·카카오

| 기능                                     | 지원   | 비고                                                                                                                                                       |
| ---------------------------------------- | ------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 네이버 서치어드바이저 등록·사이트맵 제출 | 아니오 | 공개 API 없음. 소유 확인 메타 태그(`naver-site-verification`)는 PR로 추가하고, 사이트 추가와 사이트맵 제출은 단계별로 안내함. 소유 확인은 매년 갱신해야 함 |
| 카카오 공유 미리보기 캐시 초기화         | 아니오 | 카카오 디벨로퍼스의 공식 도구로만 URL 하나씩 초기화할 수 있음 → 도구 링크로 안내                                                                           |

출처:

- https://searchadvisor.naver.com/guide/request-feed
- https://developers.kakao.com/docs/en/tool/common

## 미검증 항목 (구현할 때 실제 호출로 확인)

- Vercel: 루트 도메인의 A 레코드 값도 프로젝트마다 다른지(설정 API 값을 그대로 쓰면 영향 없음)
- Vercel: `deploymentId` 재배포가 바뀐 환경변수를 반영하는지(`gitSource` 방식을 쓰므로 영향 없음)
- Vercel: 연동 웹훅에 플랜 제한이 있는지
- Cloudflare: OAuth 권한 이름, 존 단위 제한 가능 여부, 토큰 수명
- Cloudflare: 미리 채운 토큰 생성 링크에서 특정 존 ID 지정이 되는지
- Supabase: OAuth 토큰의 정확한 수명과 refresh token 회전 여부
- Supabase: OAuth 앱으로 플랫폼 웹훅·사용량 API를 호출할 수 있는지
- Supabase: `uri_allow_list`의 쉼표 구분 형식(셀프 호스팅 문서에만 명시됨)
- Supabase: Auth 설정을 조회할 때 Google 시크릿이 가려져서 오는지
- Google: Search Console·Site Verification 범위를 쓰려면 Google OAuth 앱 검증이 필요한지
- PageSpeed Insights 할당량 수치
