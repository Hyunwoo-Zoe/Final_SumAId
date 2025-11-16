
DB-New: 이번 DB 구축 신규 코드 가이드

이 문서는 이번 스프린트에서 새로 추가/수정된 DB 관련 코드만 정리합니다. (기존 기능·문서 제외)

0) 개요

목표: 요약 서비스의 메타데이터(User/Summary/File/AccessLog)와 파일 스토리지를 환경별로 안전하게 운영

설계 포인트

Dev: SQLite + local storage, 자동 테이블 생성, 로컬 다운로드 디버그 라우트

Prod: Postgres + S3/MinIO, Alembic 마이그레이션, presigned URL로 직접 다운로드

모든 타임스탬프 UTC, 중요한 제약(고유키/보안) 코드 레벨 강제

1) 신규/수정 파일 트리
app/
├─ config/
│  └─ settings.py            # ✅ 신규: 환경설정 + prod 안전장치
├─ infra/
│  ├─ db.py                  # ✅ 신규: 비동기 DB 엔진/세션 + dev 자동 create_all
│  └─ s3.py                  # ✅ 신규: local/S3 스토리지 추상화 + presign
├─ domain/
│  └─ models.py              # ✅ 신규: User/Summary/File/AccessLog ORM + Unique Index
├─ controller/
│  ├─ auth_controller.py                 # ✅ 신규: signup/login/me
│  ├─ me_summaries_controller.py         # ✅ 신규: 내 요약 조회/다운로드 URL
│  ├─ summary_admin_controller.py        # ✅ 신규: 관리자 요약/다운로드/삭제
│  ├─ logs_controller.py                 # ✅ 신규: AccessLog 조회
│  ├─ webhook_controller.py              # ✅ 신규: (owner,source,title) 업서트
│  ├─ health_controller.py               # ✅ 신규: ping/health
│  └─ debug_controller.py                # ✅ 신규: local-download (dev 전용)
├─ security/
│  ├─ tokens.py               # ✅ 신규: JWT 발급/검증
│  ├─ passwords.py            # ✅ 신규: bcrypt 해시/재해시
│  ├─ deps.py                 # ✅ 신규: get_db(), 인증/권한 DI
│  └─ rate_limit.py           # ✅ 신규: SlowAPI limiter
├─ common/
│  ├─ request_logging.py      # ✅ 신규: JSON 요청 로깅
│  ├─ security_headers.py     # ✅ 신규: 보안 헤더
│  ├─ error_handlers.py       # ✅ 신규: 에러 포맷 표준화
│  └─ json_logger.py          # ✅ 신규: 루트 로거 JSON 포맷
├─ alembic/                   # ✅ 신규: 스키마 마이그레이션
│  ├─ versions/
│  │  └─ 20251027_000000_init.py
│  └─ alembic.ini (프로젝트 루트에 app/alembic.ini 사용)
└─ main.py                    # ✅ 수정: lifespan에서 dev 자동 init, 미들웨어/라우트 등록

2) 환경 변수 (.env 예시)
# 공통
ENV=dev                        # dev | prod
JWT_SECRET=changeme_32chars_minimum_length_required
BCRYPT_ROUNDS=12

# DB
DB_URL=sqlite+aiosqlite:///./dev.db
# (prod) DB_URL=postgresql+asyncpg://USER:PASS@HOST:5432/DB

# Storage
STORAGE_MODE=local             # local | s3
LOCAL_STORAGE_ROOT=./_dev_storage

# S3/MinIO (prod에만 필요)
S3_ENDPOINT=https://s3.example.com
S3_ACCESS_KEY=...
S3_SECRET_KEY=...
S3_BUCKET=summary-files
S3_REGION=ap-northeast-2
PRESIGN_EXPIRES_SEC=900

# CORS
ALLOW_ORIGINS=http://localhost:3000


Prod 안전장치

ENV=prod면: DB_URL은 postgres만 허용, ALLOW_ORIGINS 빈값(비허용) 권장, JWT_SECRET 32자 이상 필수

3) 모델 스키마 (요약)
User

email(uni), password_hash, role(user|admin), status(active|suspended)

created_at, updated_at (UTC)

Summary

owner_id(FK User), source_doc_id, title, model, tokens, created_at, updated_at

Unique Index: (owner_id, source_doc_id, title) → 웹훅 업서트 충돌 방지

File

summary_id(FK Summary), path(스토리지 키), format, size_bytes, checksum, created_at

AccessLog

actor_id, summary_id, action("download"), ip, ua, ts(UTC)

4) DB 연결 & 세션 (비동기)

app/infra/db.py

create_async_engine(settings.db_url, ...)

AsyncSessionLocal 팩토리 → security/deps.py::get_db()로 DI

dev 전용: init_db_if_needed()에서 create_all() 수행

Tip (초기 에러 방지)

PYTHONPATH=. 환경 하에서 실행 (모듈 경로 문제 피하기)

uvicorn 예시:

PYTHONPATH=. uvicorn app.main:app --reload --port 8001

5) 스토리지 추상화

app/infra/s3.py

local 모드: 안전 경로 _safe_local_path(), 원자적 쓰기(tmp→rename), 디버그 다운로드 /debug/local-download?key=...

s3 모드: presign_get(key)로 만료 시간 반영된 다운로드 URL 발급

컨트롤러는 스토리지 모드를 의존하지 않도록 추상화 함수만 호출

6) 마이그레이션 (Alembic)

최초 생성 이후:

PYTHONPATH=. alembic -c app/alembic.ini upgrade head


새 스키마 변경 시:

app/domain/models.py 수정

리비전 생성

PYTHONPATH=. alembic -c app/alembic.ini revision -m "add something" --autogenerate


적용

PYTHONPATH=. alembic -c app/alembic.ini upgrade head

7) 신규 엔드포인트(요약)

이번 DB 구축과 직접 연결되는 라우트만 열거

Auth

POST /auth/signup — 회원가입(+JWT)

POST /auth/login — 로그인(+JWT)

GET /auth/me — 현재 사용자

내 요약

GET /me/summaries — 본인 요약 목록(검색/페이지네이션)

GET /me/summaries/{sid} — 상세 + 파일 메타

GET /me/summaries/{sid}/download — 스토리지 모드별 다운로드 URL 발급 + AccessLog 기록

관리자

GET /admin/summaries / GET /admin/summaries/{sid}

GET /admin/summaries/{sid}/download — 관리자 presign/local URL

DELETE /admin/summaries/{sid} — 스토리지 삭제 → DB 메타 삭제

GET /admin/logs/access — 다운로드 접근 로그

웹훅

POST /webhook/summary-created
→ 헤더 X-Webhook-Secret 검증, (owner_id, source_doc_id, title) 업서트

헬스/디버그

GET /system/ping / GET /system/health

GET /debug/local-download?key=... (dev 전용)

8) 빠른 시작 (Dev)
# 1) 가상환경 & 설치
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

# 2) .env 작성 (위 샘플 사용: SQLite + local storage)
cp .env.example .env  # 없다면 수동 생성

# 3) DB 초기화 (dev는 자동 create_all, alembic도 사용 가능)
PYTHONPATH=. alembic -c app/alembic.ini upgrade head

# 4) 서버 실행
PYTHONPATH=. uvicorn app.main:app --reload --port 8001

9) 운영 체크리스트 (Prod)

 ENV=prod, DB_URL=postgresql+asyncpg://...

 JWT_SECRET 32자+

 ALLOW_ORIGINS 공란 또는 리버스 프록시로 CORS 제어

 STORAGE_MODE=s3 및 S3/MinIO 자격/버킷/리전 설정

 Alembic 최신 반영: upgrade head

 헬스체크: /system/health OK

 presigned 다운로드 실제 파일 열람 확인

10) 트러블슈팅

ModuleNotFoundError / 상대 경로 임포트 실패
→ 실행 전 PYTHONPATH=. 지정, 또는 IDE 런 설정에서 워킹디렉터리 프로젝트 루트로 지정

SQLite 파일 권한/락 문제
→ dev에서 동시 접근 최소화, 필요 시 파일 삭제 후 재생성

presigned URL 403
→ 시계 불일치(NTP), 버킷/정책/리전 불일치, 만료시간 초과 확인

중복 요약 업로드
→ 웹훅은 고유키 (owner_id, source_doc_id, title) 업서트로 해결. 키 충돌 시 기존 파일 메타 교체 로직 확인

11) 보안 메모

모든 타임스탬프 UTC 저장, 다운로드 시 AccessLog 반드시 기록

dev용 /debug/local-download는 prod에서 비활성

비밀번호는 bcrypt로 해시, 라운드 변경 시 재해시 업그레이드 지원

JWT는 sub/iat/nbf/exp 포함, issuer/audience 옵션화