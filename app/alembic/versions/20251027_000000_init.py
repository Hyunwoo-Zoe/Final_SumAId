"""init schema: users, summaries, files, access_logs"""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql as psql

# revision identifiers, used by Alembic.
revision = "20251027_000000"
down_revision = None
branch_labels = None
depends_on = None

def tz_timestamp():
    return sa.TIMESTAMP(timezone=True)

def upgrade() -> None:
    # PG ENUM: 이미 있을 수 있으므로 생성하지 않음(create_type=False)
    role_enum   = psql.ENUM("user", "admin", name="role_enum",   schema="public", create_type=False)
    status_enum = psql.ENUM("active", "suspended", name="status_enum", schema="public", create_type=False)

    # users
    op.create_table(
        "users",
        sa.Column("id", sa.String(), primary_key=True),
        sa.Column("email", sa.String(length=255), nullable=False, unique=True),
        sa.Column("password_hash", sa.String(length=255), nullable=False),
        sa.Column("role", role_enum, nullable=False, server_default="user"),
        sa.Column("status", status_enum, nullable=False, server_default="active"),
        sa.Column("created_at", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.Column("updated_at", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
    )
    op.create_index("ix_users_email", "users", ["email"])

    # summaries
    op.create_table(
        "summaries",
        sa.Column("id", sa.String(), primary_key=True),
        sa.Column("owner_id", sa.String(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("source_doc_id", sa.String(length=255), nullable=False),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("model", sa.String(length=128), nullable=False),
        sa.Column("tokens", sa.BigInteger(), nullable=False),
        sa.Column("created_at", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.Column("updated_at", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
    )
    op.create_index("ix_summaries_owner_id", "summaries", ["owner_id"])
    op.create_index("uq_summ_owner_doc_title", "summaries", ["owner_id", "source_doc_id", "title"], unique=True)

    # files
    op.create_table(
        "files",
        sa.Column("id", sa.String(), primary_key=True),
        sa.Column("summary_id", sa.String(), sa.ForeignKey("summaries.id", ondelete="CASCADE"), nullable=False),
        sa.Column("path", sa.String(length=512), nullable=False),
        sa.Column("format", sa.String(length=32), nullable=False, server_default="markdown"),
        sa.Column("size_bytes", sa.BigInteger(), nullable=False),
        sa.Column("checksum", sa.String(length=128), nullable=False),
        sa.Column("created_at", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
    )
    op.create_index("ix_files_summary_id", "files", ["summary_id"])

    # access_logs
    op.create_table(
        "access_logs",
        sa.Column("id", sa.String(), primary_key=True),
        sa.Column("actor_id", sa.String(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.Column("action", sa.String(length=32), nullable=False),
        sa.Column("summary_id", sa.String(), sa.ForeignKey("summaries.id", ondelete="SET NULL"), nullable=True),
        sa.Column("ip", sa.String(length=64), nullable=False),
        sa.Column("ua", sa.String(length=255), nullable=False),
        sa.Column("ts", tz_timestamp(), server_default=sa.text("CURRENT_TIMESTAMP")),
    )
    op.create_index("ix_access_logs_summary", "access_logs", ["summary_id"])
    op.create_index("ix_access_logs_actor", "access_logs", ["actor_id"])


def downgrade() -> None:
    op.drop_index("ix_access_logs_actor", table_name="access_logs")
    op.drop_index("ix_access_logs_summary", table_name="access_logs")
    op.drop_table("access_logs")

    op.drop_index("ix_files_summary_id", table_name="files")
    op.drop_table("files")

    op.drop_index("uq_summ_owner_doc_title", table_name="summaries")
    op.drop_index("ix_summaries_owner_id", table_name="summaries")
    op.drop_table("summaries")

    op.drop_index("ix_users_email", table_name="users")
    op.drop_table("users")

    # ENUM은 다른 개체가 사용할 수 있으니 여기서는 삭제하지 않음(안전)
    # 필요시 수동 정리: DROP TYPE IF EXISTS public.role_enum, public.status_enum;
