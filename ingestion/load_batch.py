"""Load the next batch from RAW_SOURCE (the simulated source system) into RAW (the landing zone).

Usage (from the repo root):
    python ingestion/load_batch.py --until 2021-03-31   # initial load: everything up to that day
    python ingestion/load_batch.py                      # next batch: the next LOAD_BATCH_DAYS days (default 3)
    python ingestion/load_batch.py --dry-run            # print what the next batch would load, write nothing
    python ingestion/load_batch.py --reset --until ...  # drop RAW and start over (RAW is rebuilt from RAW_SOURCE)

Each run simulates the source system as it looked at a cut-off ("now" in the simulation).
The batch covers the window [window_start, window_end): window_start is the previous
batch's window_end, read from RAW.DELIVERY_CENTER.LOAD_BATCHES. Cut-offs are midnight UTC,
the source's own clock (timestamps in the source are UTC).

  orders      every order created before window_end that has ANY lifecycle timestamp
              (created ... finished) inside the window. Created in the window = a new order;
              only a later timestamp in the window = an update of an order sent before.
              Timestamps at or after window_end are sent as null: they haven't happened yet.
              The final order_status can't be hidden the same way (the source has no time of
              status change), so RAW can hold FINISHED with finished = null; dbt's is_closed
              flag handles it.
  payments,   only for orders created in the window. They have no timestamps of their own,
  deliveries  so they never change and are not re-sent with order updates.
  drivers, stores, hubs, channels, drivers_pii
              a full copy every batch: the source has no updated_at, so a full copy is the
              only way to see changes. They are small.

Every row gets _loaded_at (time of this run, UTC) and _batch_id. RAW is append-only:
staging keeps the latest row per key. About 1% of each table's rows in a batch are
inserted twice, to simulate an at-least-once source; staging must deduplicate them.

The whole batch is one transaction: it lands completely or not at all.
"""

from __future__ import annotations

import argparse
import os
import sys
from datetime import date, datetime, time, timedelta

from dotenv import load_dotenv

from utils.pii_tags import tag_pii_columns
from utils.snowflake_conn import connect_as_loader

load_dotenv()  # before reading RAW_DATABASE and LOAD_BATCH_DAYS

SOURCE = "raw_source.delivery_center"
RAW_DB = os.getenv("RAW_DATABASE", "RAW").lower()
TARGET = f"{RAW_DB}.delivery_center"
LOG = f"{TARGET}.load_batches"

TS_FORMAT = "MM/DD/YYYY HH12:MI:SS AM"
TS_COLUMNS = [
    "order_moment_created", "order_moment_accepted", "order_moment_ready",
    "order_moment_collected", "order_moment_in_expedition", "order_moment_delivering",
    "order_moment_delivered", "order_moment_finished",
]
PRIMARY_KEYS = {
    "orders": "order_id",
    "payments": "payment_id",
    "deliveries": "delivery_id",
    "drivers": "driver_id",
    "stores": "store_id",
    "hubs": "hub_id",
    "channels": "channel_id",
    "drivers_pii": "driver_id",
}
CHILD_ORDER_KEY = {"payments": "payment_order_id", "deliveries": "delivery_order_id"}
FULL_COPY = ["drivers", "stores", "hubs", "channels", "drivers_pii"]
DUPLICATE_PERCENT = 1


def ts(column: str) -> str:
    return f"to_timestamp_ntz({column}, '{TS_FORMAT}')"


CREATED = ts("order_moment_created")


def source_columns(cur, table: str) -> list[str]:
    rows = cur.execute(
        """
        select lower(column_name)
        from raw_source.information_schema.columns
        where table_schema = 'DELIVERY_CENTER' and table_name = %s and column_name <> '_LOADED_AT'
        order by ordinal_position
        """,
        (table.upper(),),
    ).fetchall()
    if not rows:
        raise SystemExit(f"{SOURCE}.{table} not found: run load_snapshot.py / gen_drivers_pii.py first")
    return [r[0] for r in rows]


def table_exists(cur, table: str) -> bool:
    return cur.execute(
        f"""
        select count(*) from {RAW_DB}.information_schema.tables
        where table_schema = 'DELIVERY_CENTER' and table_name = %s
        """,
        (table.upper(),),
    ).fetchone()[0] > 0


def create_targets(cur, columns: dict[str, list[str]]) -> None:
    """Create the RAW tables (source columns + _loaded_at + _batch_id) and the batch log."""
    for table, cols in columns.items():
        cur.execute(f"""
            create table if not exists {TARGET}.{table} as
            select {", ".join(cols)}, sysdate() as _loaded_at, 0::number(38, 0) as _batch_id
            from {SOURCE}.{table}
            where false
        """)
        existing = [r[0] for r in cur.execute(
            f"""
            select lower(column_name) from {RAW_DB}.information_schema.columns
            where table_schema = 'DELIVERY_CENTER' and table_name = %s order by ordinal_position
            """,
            (table.upper(),),
        )]
        if existing != [*cols, "_loaded_at", "_batch_id"]:
            raise SystemExit(f"{TARGET}.{table} has different columns than {SOURCE}.{table}: run with --reset")
        if table == "drivers_pii":
            # masked by its tag before any row goes in; every run, so an older table gets it too
            tag_pii_columns(cur, f"{TARGET}.{table}")
    cur.execute(f"""
        create table if not exists {LOG} (
            batch_id number(38, 0),
            window_start timestamp_ntz,  -- inclusive, UTC
            window_end timestamp_ntz,    -- exclusive, UTC: the simulated "now"
            loaded_at timestamp_ntz,     -- wall-clock time of the run, UTC
            new_orders number(38, 0),
            updated_orders number(38, 0)
        ) comment = 'One row per load_batch.py run'
    """)


def batch_selects(columns: dict[str, list[str]]) -> dict[str, str]:
    """The SELECT for each table in this batch. Parameters: window_start, window_end."""
    in_window = " or ".join(
        f"({ts(c)} >= %(window_start)s and {ts(c)} < %(window_end)s)" for c in TS_COLUMNS
    )
    order_cols = [
        f"iff({ts(c)} < %(window_end)s, {c}, null) as {c}" if c in TS_COLUMNS else c
        for c in columns["orders"]
    ]
    new_orders = f"""
        select order_id from {SOURCE}.orders
        where {CREATED} >= %(window_start)s and {CREATED} < %(window_end)s
    """
    selects = {
        "orders": f"""
            select {", ".join(order_cols)}
            from {SOURCE}.orders
            where {CREATED} < %(window_end)s
              and ({in_window})
        """,
    }
    for table, key in CHILD_ORDER_KEY.items():
        selects[table] = f"""
            select {", ".join(columns[table])}
            from {SOURCE}.{table}
            where {key} in ({new_orders})
        """
    for table in FULL_COPY:
        selects[table] = f"select {', '.join(columns[table])} from {SOURCE}.{table}"
    return selects


def next_window(cur, until: date | None, days: int, log_exists: bool) -> tuple[datetime, datetime] | None:
    last_end = cur.execute(f"select max(window_end) from {LOG}").fetchone()[0] if log_exists else None
    if last_end is None:
        first_day = cur.execute(f"select min({CREATED})::date from {SOURCE}.orders").fetchone()[0]
        start = datetime.combine(first_day, time())
    else:
        start = last_end
    end = datetime.combine(until + timedelta(days=1), time()) if until else start + timedelta(days=days)
    if end <= start:
        raise SystemExit(f"--until {until} is not after the last cut-off {start:%Y-%m-%d %H:%M}")

    latest = cur.execute(
        f"select max(greatest_ignore_nulls({', '.join(ts(c) for c in TS_COLUMNS)})) from {SOURCE}.orders"
    ).fetchone()[0]
    if start > latest:
        return None
    return start, end


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--until", type=date.fromisoformat, metavar="YYYY-MM-DD",
                        help="load everything up to and including this day (UTC); default: the next --days days")
    parser.add_argument("--days", type=int, default=int(os.getenv("LOAD_BATCH_DAYS", "3")),
                        help="batch size in days (default: LOAD_BATCH_DAYS or 3)")
    parser.add_argument("--dry-run", action="store_true", help="print row counts, write nothing")
    parser.add_argument("--reset", action="store_true", help="drop the RAW tables and the batch log first")
    args = parser.parse_args()
    if args.reset and args.dry_run:
        parser.error("--reset and --dry-run don't go together")

    con = connect_as_loader()
    try:
        cur = con.cursor()
        columns = {t: source_columns(cur, t) for t in PRIMARY_KEYS}

        if args.reset:
            for table in [*PRIMARY_KEYS, "load_batches"]:
                cur.execute(f"drop table if exists {TARGET}.{table}")
            print(f"Dropped the RAW tables in {TARGET}")

        log_exists = table_exists(cur, "load_batches")
        window = next_window(cur, args.until, args.days, log_exists)
        if window is None:
            print("Nothing left to load: the last cut-off is after every timestamp in the source.")
            return 0
        start, end = window
        params = {"window_start": start, "window_end": end}
        selects = batch_selects(columns)

        # Created in the window = new order; created earlier = update of an order sent before.
        new_orders, updated_orders = cur.execute(
            f"""
            select count_if({CREATED} >= %(window_start)s), count_if({CREATED} < %(window_start)s)
            from ({selects["orders"]}) o
            """,
            params,
        ).fetchone()

        if args.dry_run:
            batch_id = (cur.execute(f"select max(batch_id) from {LOG}").fetchone()[0] or 0) + 1 if log_exists else 1
            print(f"Dry run, batch {batch_id}: window [{start:%Y-%m-%d %H:%M}, {end:%Y-%m-%d %H:%M}) UTC")
            print(f"orders: {new_orders:,} new, {updated_orders:,} updates")
            for table, select in selects.items():
                n = cur.execute(f"select count(*) from ({select})", params).fetchone()[0]
                print(f"  {table:<12} {n:>9,} rows (+ about {DUPLICATE_PERCENT}% duplicates)")
            return 0

        create_targets(cur, columns)
        loaded_at = cur.execute("select sysdate()").fetchone()[0]

        cur.execute("begin")
        try:
            batch_id = (cur.execute(f"select max(batch_id) from {LOG}").fetchone()[0] or 0) + 1
            params |= {"loaded_at": loaded_at, "batch_id": batch_id}
            print(f"Batch {batch_id}: window [{start:%Y-%m-%d %H:%M}, {end:%Y-%m-%d %H:%M}) UTC")
            for table, select in selects.items():
                cols = ", ".join([*columns[table], "_loaded_at", "_batch_id"])
                cur.execute(
                    f"""
                    insert into {TARGET}.{table} ({cols})
                    select s.*, %(loaded_at)s, %(batch_id)s from ({select}) s
                    """,
                    params,
                )
                inserted = cur.rowcount
                cur.execute(
                    f"""
                    insert into {TARGET}.{table}
                    select * from {TARGET}.{table}
                    where _batch_id = %(batch_id)s
                      and mod(abs(hash({PRIMARY_KEYS[table]}, _batch_id)), 100) < {DUPLICATE_PERCENT}
                    """,
                    params,
                )
                print(f"  {table:<12} {inserted:>9,} rows + {cur.rowcount:>5,} duplicates")
            cur.execute(
                f"insert into {LOG} values"
                " (%(batch_id)s, %(window_start)s, %(window_end)s, %(loaded_at)s, %(n)s, %(u)s)",
                params | {"n": new_orders, "u": updated_orders},
            )
            cur.execute("commit")
        except BaseException:
            cur.execute("rollback")
            raise
        print(f"orders: {new_orders:,} new, {updated_orders:,} updates")

        # Check: every order created before the cut-off (and its payments and deliveries) is in RAW.
        ok = True
        expected_orders = f"select order_id from {SOURCE}.orders where {CREATED} < %(window_end)s"
        checks = {"orders": (f"select count(*) from ({expected_orders})", "order_id")}
        for table, key in CHILD_ORDER_KEY.items():
            checks[table] = (
                f"select count(*) from {SOURCE}.{table} where {key} in ({expected_orders})",
                PRIMARY_KEYS[table],
            )
        for table, (expected_sql, key) in checks.items():
            expected = cur.execute(expected_sql, params).fetchone()[0]
            loaded = cur.execute(f"select count(distinct {key}) from {TARGET}.{table}").fetchone()[0]
            ok &= loaded == expected
            print(f"check {table:<11} {loaded:>9,} distinct in RAW, {expected:>9,} expected  "
                  f"{'OK' if loaded == expected else 'MISMATCH'}")
        return 0 if ok else 1
    finally:
        con.close()


if __name__ == "__main__":
    sys.exit(main())
