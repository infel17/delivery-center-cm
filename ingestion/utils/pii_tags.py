"""Tag the PII columns of the drivers_pii tables with admin.policies.pii_source.

The tag carries a masking policy (snowflake/10_masking.sql): LOADER reads the real values,
TRANSFORMER too except the PIX key, everyone else sees them masked. Tagging is all it
takes, so every loader that creates a drivers_pii table calls tag_pii_columns right after
CREATE and before any row goes in: a recreated table (--reset, a re-run of
gen_drivers_pii.py) is never readable unmasked.
"""

from __future__ import annotations

PII_SOURCE_TAG = "admin.policies.pii_source"

# column -> tag value (the tag's allowed values: the kind of PII). snowflake/10_masking.sql
# section 5 tags tables that existed before tags did, with the same list: keep them in step.
DRIVERS_PII_COLUMNS = {
    "driver_full_name": "name",
    "driver_email": "email",
    "driver_phone": "phone",
    "driver_cpf": "cpf",
    "driver_birth_date": "birth_date",
    "driver_pix_key": "payment_credential",
}


def tag_pii_columns_sql(table: str) -> str:
    """One ALTER TABLE that tags every PII column of a drivers_pii table. Idempotent."""
    assignments = ",\n    ".join(
        f"column {column} set tag {PII_SOURCE_TAG} = '{value}'" for column, value in DRIVERS_PII_COLUMNS.items()
    )
    return f"alter table {table} modify\n    {assignments}"


def tag_pii_columns(cur, table: str) -> None:
    cur.execute(tag_pii_columns_sql(table))
