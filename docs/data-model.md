# 데이터 모델 (V1)

스키마의 원본은 `db/migrations/V1__init.sql`입니다. 이 문서는 각 테이블이 왜 그렇게 생겼는지를 설명합니다.

```mermaid
erDiagram
    users ||--o{ provider_connections : connects
    users ||--o{ services : owns
    services ||--o{ service_resources : groups
    provider_connections ||--o{ service_resources : "grants access to"
    services ||--o{ config_items : uses
    config_items ||--o{ config_usages : "stored or used at"
    services ||--o{ change_plans : "changed by"
    change_plans ||--|{ change_steps : "made of"
```

`audit_logs`는 의도적으로 외래 키를 두지 않아서 다이어그램에 넣지 않았습니다.

## 테이블

| 테이블                 | 역할                                                                    | 핵심 규칙                                                                                        |
| ---------------------- | ----------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| `users`                | 로그인 사용자                                                           | GitHub 로그인만 지원하므로 `github_user_id`가 고유 식별자                                        |
| `provider_connections` | 사용자가 연결한 외부 계정                                               | 설치형 연동은 토큰을 저장하지 않음. 그 외에는 엔벨로프 암호화 세 요소가 모두 있어야 함(ADR 0003) |
| `services`             | 초보자가 "내 앱"이라고 부르는 단위                                      | MVP는 Next.js만 지원                                                                             |
| `service_resources`    | 서비스에 묶인 저장소, Vercel 프로젝트, Supabase 프로젝트, Cloudflare 존 | 서비스당 종류별 1개. 외부 리소스 하나는 서비스 하나에만 속함                                     |
| `config_items`         | 논리적 설정 항목(예: `supabase.secret_key`, `site.url`)                 | 환경변수 이름과 분리된 논리 키                                                                   |
| `config_usages`        | 설정 항목이 저장되거나 쓰이는 위치                                      | 원문 대신 HMAC 지문만 저장. 위치마다 갱신 방법(API, PR, 직접)을 기록                             |
| `change_plans`         | 계획 → 확인 → 적용 → 검증 흐름의 단위                                   | 승인 시각이 없으면 실행 상태로 바꿀 수 없음                                                      |
| `change_steps`         | 계획을 이루는 개별 작업                                                 | 재시도해도 중복 적용되지 않도록 단계별 멱등성 키를 둠                                            |
| `audit_logs`           | 누가 무엇을 바꿨는지                                                    | 수정 불가. 사용자나 서비스가 삭제돼도 기록이 남음                                                |

## 변경 영향 분석은 이렇게 조회합니다

"Supabase secret 키를 재발급하면 무엇을 바꿔야 하나?"는 `config_usages`를 갱신 방법별로 묶어 조회하면 됩니다.

```sql
SELECT u.update_method, u.location_kind, u.location_ref, u.fingerprint_source
FROM config_items i
JOIN config_usages u ON u.config_item_id = i.id
WHERE i.service_id = $1 AND i.key = 'supabase.secret_key'
ORDER BY u.update_method, u.location_kind;
```

- `api`: stackpilot가 자동으로 바꾸는 위치(예: Vercel 환경변수, GitHub Actions 시크릿)
- `pull_request`: 코드 수정이 필요해 PR로 제안하는 위치
- `manual`: 사용자에게 체크리스트로 안내하는 위치(예: 로컬 `.env.local`, Google Cloud 콘솔)

## 이후 버전에서 추가할 것

- 웹훅 수신 기록: 전달 ID로 멱등성을 보장하고, 실패한 전달을 다시 처리하기 위한 테이블. GitHub는 실패한 웹훅을 자동으로 재전송하지 않습니다.
- 적용 대기 중 비밀 입력값의 임시 보관 테이블(ADR 0003 6항)
- 방문자 분석 이벤트 테이블(⑥, MVP 이후)
