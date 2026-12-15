"""Generate synthetic personal data for the existing drivers.

Usage (from the repo root):
    python ingestion/gen_drivers_pii.py

Writes RAW_SOURCE.DELIVERY_CENTER.DRIVERS_PII: one row per driver_id found in
RAW_SOURCE.DELIVERY_CENTER.DRIVERS, with a name, email, phone, CPF, date of
birth and PIX key.

Why: the Kaggle data is anonymized (Brazil's LGPD), so it has no personal data
to govern. These fake attributes exist only to demonstrate masking, hashing and
role-based access later in the project. Every value is invented by Faker:
no real person is behind any row, and emails use the reserved example.com domain.

Reproducible: each driver gets its own seed (PII_SEED + driver_id), so the same
driver always gets the same data, even if drivers are added or removed.
Re-running replaces the table.
"""

from __future__ import annotations

import os
import sys
import unicodedata
from datetime import UTC, date, datetime

import pandas as pd
from dotenv import load_dotenv
from faker import Faker
from snowflake.connector.pandas_tools import write_pandas

from utils.pii_tags import tag_pii_columns
from utils.snowflake_conn import connect_as_loader

TARGET = "raw_source.delivery_center"
TABLE = "drivers_pii"
# The orders are from Jan-Apr 2021, so ages are relative to 2021: every driver
# was 18-65 years old then.
BIRTH_FROM, BIRTH_TO = date(1955, 5, 1), date(2002, 12, 31)


def ascii_slug(text: str) -> str:
    """'João da Conceição' -> 'joao.da.conceicao' (for email addresses)."""
    plain = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return ".".join(plain.lower().split())


def fake_driver(fake: Faker, driver_id: int, seed: int, used_cpfs: set[str]) -> dict:
    fake.seed_instance(seed + driver_id)
    first, last = fake.first_name(), fake.last_name()
    cpf = fake.cpf()
    while cpf in used_cpfs:  # a CPF identifies one person: keep them unique
        cpf = fake.cpf()
    used_cpfs.add(cpf)
    return {
        "DRIVER_ID": str(driver_id),
        "DRIVER_FULL_NAME": f"{first} {last}",
        "DRIVER_EMAIL": f"{ascii_slug(f'{first} {last}')}.{driver_id}@example.com",
        "DRIVER_PHONE": fake.cellphone_number(),
        "DRIVER_CPF": cpf,
        "DRIVER_BIRTH_DATE": fake.date_between(BIRTH_FROM, BIRTH_TO).isoformat(),
        "DRIVER_PIX_KEY": fake.uuid4(),
    }


def main() -> int:
    load_dotenv()
    seed = int(os.getenv("PII_SEED", "42"))
    fake = Faker("pt_BR")

    con = connect_as_loader()
    try:
        cur = con.cursor()
        cur.execute(f"use schema {TARGET}")
        driver_ids = [int(r[0]) for r in cur.execute(
            f"select driver_id from {TARGET}.drivers order by driver_id::int")]

        used_cpfs: set[str] = set()
        df = pd.DataFrame([fake_driver(fake, d, seed, used_cpfs) for d in driver_ids])
        df["_LOADED_AT"] = datetime.now(UTC).replace(tzinfo=None).isoformat(sep=" ")

        cur.execute(f"""
            create or replace table {TARGET}.{TABLE} (
                driver_id varchar,
                driver_full_name varchar,
                driver_email varchar,
                driver_phone varchar,
                driver_cpf varchar,
                driver_birth_date varchar,
                driver_pix_key varchar,
                _loaded_at timestamp_ntz  -- UTC, same as every RAW_SOURCE table
            ) comment = 'SYNTHETIC personal data (Faker) for existing drivers; demo of PII governance'
        """)
        # CREATE OR REPLACE drops the tags: put them back before any row goes in
        tag_pii_columns(cur, f"{TARGET}.{TABLE}")
        ok, _, rows, _ = write_pandas(con, df, TABLE.upper(), database="RAW_SOURCE",
                                      schema="DELIVERY_CENTER")
        loaded = cur.execute(f"select count(*) from {TARGET}.{TABLE}").fetchone()[0]
        status = "OK" if ok and loaded == len(driver_ids) else "MISMATCH"
        print(f"{TABLE}: {loaded:,} rows for {len(driver_ids):,} drivers  {status}")
        return 0 if ok and loaded == len(driver_ids) else 1
    finally:
        con.close()


if __name__ == "__main__":
    sys.exit(main())
