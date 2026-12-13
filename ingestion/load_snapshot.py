"""Load the Kaggle CSV snapshot into RAW_SOURCE.DELIVERY_CENTER (the simulated source system).

Usage (from the repo root):
    python ingestion/load_snapshot.py               # all 7 tables
    python ingestion/load_snapshot.py stores hubs   # only some tables

For each CSV:
  1. create (or replace) a table with one VARCHAR column per CSV column,
     plus _loaded_at (load time, UTC). Every RAW_SOURCE table has this same shape:
     source columns + _loaded_at, nothing else
  2. PUT the file into an internal stage (Snowflake-managed storage)
  3. COPY INTO the table from the stage, with the file's encoding
     (stores and hubs are Latin-1, the rest UTF-8)
  4. compare the row count in Snowflake with the row count of the local file

All columns are text on purpose: this layer is an exact copy of the source.
Type casting happens in dbt staging, where a bad value fails a test instead of
failing the load. Re-running is safe: every table is replaced, never appended.
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

from utils.snowflake_conn import connect_as_loader

REPO_ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = REPO_ROOT / "data"
TARGET = "raw_source.delivery_center"
STAGE = f"{TARGET}.snapshot_stage"
TABLES = ["channels", "hubs", "stores", "drivers", "orders", "payments", "deliveries"]


def detect_encoding(path: Path) -> str:
    """UTF-8 if the whole file decodes as UTF-8, otherwise Latin-1."""
    try:
        path.read_bytes().decode("utf-8")
        return "utf-8"
    except UnicodeDecodeError:
        return "latin-1"


def read_header(path: Path, encoding: str) -> list[str]:
    with path.open(encoding=encoding, newline="") as f:
        return next(csv.reader(f))


def count_rows(path: Path, encoding: str) -> int:
    with path.open(encoding=encoding, newline="") as f:
        return sum(1 for _ in csv.reader(f)) - 1  # minus the header


def setup(cur) -> None:
    cur.execute(f"use schema {TARGET}")
    cur.execute(f"create stage if not exists {STAGE} comment = 'Kaggle CSV snapshot files'")
    for name, encoding in (("ff_csv_utf8", "UTF8"), ("ff_csv_latin1", "ISO-8859-1")):
        cur.execute(f"""
            create or replace file format {TARGET}.{name}
                type = csv
                skip_header = 1
                field_optionally_enclosed_by = '"'
                empty_field_as_null = true
                encoding = '{encoding}'
        """)


def load_table(cur, table: str) -> tuple[int, int]:
    path = DATA_DIR / f"{table}.csv"
    encoding = detect_encoding(path)
    columns = read_header(path, encoding)
    file_format = "ff_csv_latin1" if encoding == "latin-1" else "ff_csv_utf8"

    column_ddl = ",\n    ".join(f"{c} varchar" for c in columns)
    cur.execute(f"""
        create or replace table {TARGET}.{table} (
            {column_ddl},
            _loaded_at timestamp_ntz
        )
    """)

    # PUT uploads the local file; it is gzip-compressed on the way.
    cur.execute(f"put 'file://{path.as_posix()}' @{STAGE}/{table}/ auto_compress = true overwrite = true")

    positions = ", ".join(f"${i}" for i in range(1, len(columns) + 1))
    cur.execute(f"""
        copy into {TARGET}.{table} ({", ".join(columns)}, _loaded_at)
        from (
            -- sysdate() is UTC as timestamp_ntz, independent of the session timezone
            select {positions}, sysdate()
            from @{STAGE}/{table}/
        )
        file_format = (format_name = '{TARGET}.{file_format}')
        on_error = abort_statement
        force = true
    """)

    loaded = cur.execute(f"select count(*) from {TARGET}.{table}").fetchone()[0]
    return loaded, count_rows(path, encoding)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("tables", nargs="*", choices=TABLES, metavar="table",
                        help=f"tables to load (default: all). One of: {', '.join(TABLES)}")
    args = parser.parse_args()
    tables = args.tables or TABLES

    con = connect_as_loader()
    ok = True
    try:
        cur = con.cursor()
        setup(cur)
        for table in tables:
            loaded, expected = load_table(cur, table)
            status = "OK" if loaded == expected else "MISMATCH"
            ok &= loaded == expected
            print(f"{table:<11} {loaded:>9,} rows in Snowflake, {expected:>9,} in file  {status}")
    finally:
        con.close()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
