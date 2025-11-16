#!/bin/bash
# setup_env.sh
# UCWARE Admin API 환경 설정(패키지/venv/.env/DB 정리/마이그레이션까지)

set -euo pipefail

echo "[1] 시스템 패키지 설치 (redis/postgres 클라이언트 등)"
sudo apt update
sudo apt install -y redis-server postgresql-client jq

echo "[2] Python 가상환경 생성 및 활성화"
python3 -m venv .venv
source .venv/bin/activate

echo "[3] pip 패키지 설치"
pip install --upgrade pip
pip install -r requirements.txt
# Alembic이 동기 드라이버로 붙을 수 있으므로 psycopg2-binary 추가
pip install "psycopg2-binary==2.9.9" "asyncpg==0.29.*" "alembic>=1.13.0"

echo
echo "🤖 LLM/Embedding Provider 선택:"
echo "  1) openai"
echo "  2) hf (HuggingFace)"
read -p "선택 [1/2]: " PROVIDER_CHOICE

echo -n "🔑 Tavily API Key: "
read -r TAVILY_API_KEY

if [ "${PROVIDER_CHOICE:-1}" == "2" ]; then
  LLM_PROVIDER="hf"
  EMBEDDING_MODEL_NAME="sentence-transformers/all-MiniLM-L6-v2"
  LLM_MODEL_NAME="google/gemma-7b-it"
  OPENAI_API_KEY=""
else
  LLM_PROVIDER="openai"
  EMBEDDING_MODEL_NAME="text-embedding-ada-002"
  LLM_MODEL_NAME="gpt-3.5-turbo"
  echo -n "🔑 OpenAI API Key: "
  read -r OPENAI_API_KEY
fi

echo
echo "[4] 환경/DB/스토리지 설정 (.env 생성)"
# ===== ENV =====
read -p "환경 (dev/prod) [기본: prod]: " ENV_INPUT
ENV_INPUT=${ENV_INPUT:-prod}
if [ "$ENV_INPUT" != "dev" ] && [ "$ENV_INPUT" != "prod" ]; then
  echo "❌ ENV는 dev 또는 prod만 허용"; exit 1
fi

# ===== DB =====
if [ "$ENV_INPUT" = "prod" ]; then
  read -p "PostgreSQL DB URL [기본: postgresql+asyncpg://sumaid:skku_sumaid@127.0.0.1:5432/sumaid]: " DB_URL_INPUT
  DB_URL="${DB_URL_INPUT:-postgresql+asyncpg://sumaid:skku_sumaid@127.0.0.1:5432/sumaid}"
else
  DB_URL="sqlite+aiosqlite:///./dev.db"
fi

# DB명 추출(정리 옵션에 사용)
DB_NAME=""
if [[ "$DB_URL" == postgresql+asyncpg://* ]]; then
  DB_NAME="${DB_URL##*/}"
fi

# ===== JWT =====
read -p "JWT Secret(빈 입력 시 자동 생성, 32자 이상): " JWT_SECRET_INPUT
if [ -z "$JWT_SECRET_INPUT" ]; then
  # 영문/숫자 64자 자동 생성
  JWT_SECRET_INPUT=$(python3 - <<'PY'
import secrets, string
alphabet = string.ascii_letters + string.digits
print(''.join(secrets.choice(alphabet) for _ in range(64)))
PY
)
fi
if [ ${#JWT_SECRET_INPUT} -lt 32 ]; then
  echo "❌ JWT_SECRET은 32자 이상이어야 함"; exit 1
fi

# ===== ALLOW_ORIGINS =====
if [ "$ENV_INPUT" = "prod" ]; then
  read -p "ALLOW_ORIGINS(쉼표구분, 예: https://admin.your-domain.com,http://localhost:3000): " ALLOW_ORIGINS_INPUT
  if [ -z "$ALLOW_ORIGINS_INPUT" ] || [ "$ALLOW_ORIGINS_INPUT" = "*" ]; then
    echo "❌ prod에서는 ALLOW_ORIGINS='*' 금지. 명시 도메인 필요"; exit 1
  fi
else
  ALLOW_ORIGINS_INPUT="http://localhost:3000"
fi

# ===== Storage =====
read -p "스토리지 모드 (local/s3) [기본: s3]: " STORAGE_MODE_INPUT
STORAGE_MODE_INPUT=${STORAGE_MODE_INPUT:-s3}

S3_CONFIG=""
if [ "$STORAGE_MODE_INPUT" = "s3" ]; then
  read -p "S3 Endpoint [기본: http://127.0.0.1:9000]: " S3_ENDPOINT_INPUT
  S3_ENDPOINT_INPUT=${S3_ENDPOINT_INPUT:-http://127.0.0.1:9000}
  read -p "S3 Region [기본: ap-northeast-2]: " S3_REGION_INPUT
  S3_REGION_INPUT=${S3_REGION_INPUT:-ap-northeast-2}
  read -p "S3 Bucket [예: summary-files]: " S3_BUCKET_INPUT
  if [ -z "$S3_BUCKET_INPUT" ]; then echo "❌ S3 Bucket은 필수"; exit 1; fi
  read -p "S3 Access Key [예: sumaidsvc]: " S3_ACCESS_KEY_INPUT
  if [ -z "$S3_ACCESS_KEY_INPUT" ]; then echo "❌ S3 Access Key는 필수"; exit 1; fi
  read -p "S3 Secret Key: " S3_SECRET_KEY_INPUT
  if [ -z "$S3_SECRET_KEY_INPUT" ]; then echo "❌ S3 Secret Key는 필수"; exit 1; fi
  read -p "Presign 만료(초) [기본: 900]: " PRESIGN_EXPIRES_INPUT
  PRESIGN_EXPIRES_INPUT=${PRESIGN_EXPIRES_INPUT:-900}

  S3_CONFIG="
S3_ENDPOINT=$S3_ENDPOINT_INPUT
S3_REGION=$S3_REGION_INPUT
S3_BUCKET=$S3_BUCKET_INPUT
S3_ACCESS_KEY=$S3_ACCESS_KEY_INPUT
S3_SECRET_KEY=$S3_SECRET_KEY_INPUT
S3_PRESIGN_EXPIRES_SEC=$PRESIGN_EXPIRES_INPUT"
else
  STORAGE_MODE_INPUT="local"
fi

# ===== .env 작성 =====
cat > .env <<EOF
# Core
ENV=$ENV_INPUT
ALLOW_ORIGINS=$ALLOW_ORIGINS_INPUT

# Database
DB_URL=$DB_URL

# Auth (JWT)
JWT_SECRET=$JWT_SECRET_INPUT
BCRYPT_ROUNDS=12

# Storage
STORAGE_MODE=$STORAGE_MODE_INPUT
LOCAL_STORAGE_ROOT=./_dev_storage$S3_CONFIG

# Webhook
WEBHOOK_SECRET=dev-webhook-secret

# VectorDB / Cleanup
ENABLE_CLEANUP=false
CHROMA_HOST=localhost
CHROMA_PORT=9000

# Redis
REDIS_HOST=localhost
REDIS_PORT=6379
REDIS_DB=0
REDIS_TTL=604800

# LLM / Embedding
LLM_PROVIDER=$LLM_PROVIDER
EMBEDDING_MODEL_NAME=$EMBEDDING_MODEL_NAME
LLM_MODEL_NAME=$LLM_MODEL_NAME
OPENAI_API_KEY="$OPENAI_API_KEY"
TAVILY_API_KEY="$TAVILY_API_KEY"
EOF

echo "[✔] .env 생성 완료"

# ===== Alembic ini 보정(없으면 생성) =====
if [ ! -f app/alembic.ini ]; then
  echo "[+] app/alembic.ini 생성"
  cat > app/alembic.ini <<'INI'
[alembic]
script_location = app/alembic
prepend_sys_path = .
timezone = UTC
sqlalchemy.url = sqlite:///./dev.db

[loggers]
keys = root,sqlalchemy,alembic

[handlers]
keys = console

[formatters]
keys = generic

[logger_root]
level = WARN
handlers = console

[logger_sqlalchemy]
level = WARN
handlers =
qualname = sqlalchemy.engine

[logger_alembic]
level = INFO
handlers =
qualname = alembic

[handler_console]
class = StreamHandler
args = (sys.stderr,)
level = NOTSET
formatter = generic

[formatter_generic]
format = %(levelname)-5.5s [%(name)s] %(message)s
datefmt = %Y-%m-%d %H:%M:%S
INI
fi

# ===== 기존 DB 잔재 정리 옵션 =====
echo
if [[ "$ENV_INPUT" = "prod" && "$DB_NAME" != "" ]]; then
  read -p "기존 DB 잔재(ENUM role_enum/status_enum & 부분 생성 테이블) 정리할까요? [y/N]: " DO_CLEAN
  if [[ "${DO_CLEAN:-N}" =~ ^[yY]$ ]]; then
    echo "[!] DB 찌꺼기 정리 중 (db=$DB_NAME)"
    # ENUM/부분 생성 테이블 잔재 제거 (superuser 권한 필요 → postgres 로 실행)
    sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 <<'SQL'
DO $$
DECLARE r RECORD;
BEGIN
  FOR r IN
    SELECT n.nspname AS schema, t.typname
    FROM pg_type t
    JOIN pg_namespace n ON n.oid=t.typnamespace
    WHERE t.typname IN ('role_enum','status_enum')
  LOOP
    EXECUTE format('DROP TYPE %I.%I CASCADE', r.schema, r.typname);
  END LOOP;
END$$;
SQL
    echo "[✔] ENUM 정리 완료"
  fi
fi

# ===== 마이그레이션 실행 =====
echo
read -p "Alembic 마이그레이션을 바로 적용할까요? [Y/n]: " DO_MIGRATE
DO_MIGRATE=${DO_MIGRATE:-Y}
if [[ "$DO_MIGRATE" =~ ^[Yy]$ ]]; then
  # .env를 환경으로 export
  set -a; source .env; set +a
  # 일부 셸에서 ENV 프리셋 충돌 방지
  export ENV=${ENV:-$ENV_INPUT}
  echo "[→] 마이그레이션 실행: PYTHONPATH=. alembic -c app/alembic.ini upgrade head"
  PYTHONPATH=. alembic -c app/alembic.ini upgrade head
  echo "[✔] 마이그레이션 완료"
fi

echo
echo "[완료] 환경 설정이 끝났습니다."
echo "다음으로 서버를 실행하세요:"
echo "  source .venv/bin/activate"
echo "  PYTHONPATH=. uvicorn app.main:app --host 0.0.0.0 --port 8001"
echo
echo "헬스체크:"
echo "  curl -s http://127.0.0.1:8001/system/health | jq ."
