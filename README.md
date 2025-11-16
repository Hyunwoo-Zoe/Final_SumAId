# SumAID 환경 설정 가이드

## 1. setup_env.sh 실행 시 입력 값 가이드

아래 순서대로 프롬프트가 나옵니다. 각 항목마다 무엇을 입력해야 하는지와 예시를 정리했습니다.

### (1) LLM/Embedding Provider 선택

**프롬프트:**
```
사용할 LLM/Embedding Provider를 선택하세요: [1=openai / 2=hf]
```

**입력 가이드:**
- KT Cloud에서 비용/키 관리 단순화: `2` (HuggingFace) 추천
- OpenAI를 쓰면 OPENAI_API_KEY를 추가로 입력해야 함

**예시:** `2`

---

### (2) Tavily API Key

**프롬프트:**
```
🔑 Tavily API Key를 입력하세요:
```

**입력 가이드:**
- 웹검색 기능을 쓸 때만 필요
- 없으면 빈값으로 Enter

**예시:** (비워두기 가능)

---

### (3) OpenAI API Key (OpenAI 선택 시만)

**프롬프트:**
```
🔑 OpenAI API Key를 입력하세요:
```

**입력 가이드:**
- OpenAI를 선택했을 때만 필요
- 키 없으면 HuggingFace로 진행 권장

**예시:** `sk-...` (없으면 2번(HF)로 다시 실행)

---

### (4) 환경(env) 선택: dev/prod

**프롬프트:**
```
환경 (dev/prod) [기본: dev]:
```

**입력 가이드:**
- 개발/테스트: `dev` (별도 DB 없이 SQLite 사용)
- 운영: `prod` (반드시 PostgreSQL 사용)

**예시:**
- 로컬·1차 점검: `dev`
- KT Cloud 운영: `prod`

---

### (5) PostgreSQL DB URL (prod일 때만)

**프롬프트:**
```
PostgreSQL DB URL (postgresql+asyncpg://user:pass@host:5432/db):
```

**입력 규칙:**
- 형식: `postgresql+psycopg2://USER:PASS@HOST:PORT/DBNAME` 또는 `postgresql+asyncpg://...`
- KT Cloud 예시 (우리가 만든 계정):
  - 유저: `sumaid`
  - 비번: `skku_sumaid`
  - DB: `sumaid`
  - 호스트: `127.0.0.1`

**예시:**
```
postgresql+psycopg2://sumaid:skku_sumaid@127.0.0.1:5432/sumaid
```

---

### (6) JWT Secret (prod일 때만, 32자 이상)

**프롬프트:**
```
JWT Secret (32자 이상 필수):
```

**입력 규칙:**
- 최소 32자, 영문/숫자/기호 섞기

**예시 (그대로 사용 가능):**
```
skku_SumAID_jwt_2025_Ah9pT3rQ6vX2mN7yZ1wK4uB8
```

---

### (7) 스토리지 모드 선택: local/s3

**프롬프트:**
```
스토리지 모드 (local/s3) [기본: local]:
```

**입력 가이드:**
- 파일 업로드/요약 결과를 서버 로컬 디스크에 저장: `local`
- S3 또는 MinIO 사용: `s3`

**예시:**
- 첫 배포·간단 점검: `local`
- 운영에서 객체 스토리지 활용: `s3`

---

### (7-1) s3 선택 시 추가 입력 5개

#### S3 Endpoint
- AWS S3: `https://s3.ap-northeast-2.amazonaws.com`
- MinIO(내부): `http://<MINIO_HOST>:9000`

#### S3 Access Key
- 발급 받은 키 (예: `MINIO_ACCESS_KEY`)

#### S3 Secret Key
- 발급 받은 시크릿 (예: `MINIO_SECRET_KEY`)

#### S3 Bucket
- 사용할 버킷명 (예: `sumaid-prod`)

#### S3 Region [기본: ap-northeast-2]
- 리전 문자열 (MinIO면 빈값/기본도 OK)

---

## 2. .env에 최종 반영되는 주요 항목 (요약)

| 항목 | 설명 |
|------|------|
| `ENV` | dev 또는 prod |
| `DB_URL` | SQLite(dev) 또는 PostgreSQL(prod) 연결 문자열 |
| `JWT_SECRET` | 32자 이상 (운영 필수) |
| `STORAGE_MODE` | local 또는 s3 |
| `S3_*` | s3 선택 시 엔드포인트/키/버킷/리전 |
| `REDIS_HOST\|PORT\|DB\|TTL` | 기본값 그대로 사용 가능 (로컬 Redis) |
| `LLM_PROVIDER\|EMBEDDING_MODEL_NAME\|LLM_MODEL_NAME` | 선택에 따라 자동 세팅 |
| `ALLOW_ORIGINS` | 기본 * (운영에서 보안상 필요 시 도메인으로 제한) |

---

## 3. 데이터베이스 마이그레이션

### dev 환경 (SQLite)
```bash
PYTHONPATH=. alembic -c app/alembic.ini upgrade head
```

### prod 환경 (PostgreSQL)
```bash
# Postgres가 떠 있어야 함 (KT Cloud VM에선 이미 구성)
PYTHONPATH=. alembic -c app/alembic.ini upgrade head
```

**참고:** 에러가 나면 메시지 그대로 전달하면 됩니다. (enum 관련 충돌은 이미 코드에 우회 로직 반영)

---

## 4. Redis/서버 기동 (KT Cloud 비-systemd 환경)

### Redis 실행 (데몬)
```bash
sudo redis-server /etc/redis/redis.conf --daemonize yes
redis-cli ping   # PONG 확인
```

### API 서버 실행
```bash
# 포그라운드 실행
PYTHONPATH=. uvicorn app.main:app --host 0.0.0.0 --port 8001

# 또는 백그라운드 실행
nohup bash -lc 'PYTHONPATH=. uvicorn app.main:app --host 0.0.0.0 --port 8001' > app.out 2>&1 &
```

---

## 5. 1회용 스모크 테스트 (관리자 계정 생성)

### 회원가입
```bash
curl -sS -X POST http://127.0.0.1:8001/auth/signup \
  -H 'Content-Type: application/json' \
  -d '{"email":"admin@sumaid.local","password":"Skku_admin#2025"}'
```

### 로그인
```bash
curl -sS -X POST http://127.0.0.1:8001/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"admin@sumaid.local","password":"Skku_admin#2025"}'
```

### API 확인
응답에서 받은 `access_token`으로 API 확인:

```bash
TOKEN=...  # 위 응답에서 복사
curl -sS http://127.0.0.1:8001/vector/statistics -H "Authorization: Bearer $TOKEN"
```

### 권한 설정
권한 문제 발생 시 DB에서 role을 admin으로 변경:

```bash
# prod(Postgres) 예시
PGPASSWORD=skku_sumaid psql -h 127.0.0.1 -U sumaid -d sumaid \
  -c "UPDATE users SET role='admin' WHERE email='admin@sumaid.local';"
```

---

## 6. 자주 겪는 이슈 (빠른 해결)

### ENV 충돌
- `echo "$ENV"`가 dev/prod가 아니면 `unset ENV` 후 다시 실행

### Redis 미기동
- `redis-cli ping`이 안 되면:
  ```bash
  sudo redis-server /etc/redis/redis.conf --daemonize yes
  ```

### 8001 포트 접근 불가
- VM 보안그룹/방화벽에서 8001 오픈 여부 확인

### S3 업로드 실패
- 엔드포인트/버킷/키 재확인
- MinIO면 `http://host:9000` 형태 사용