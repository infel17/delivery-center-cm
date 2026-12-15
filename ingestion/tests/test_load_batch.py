"""Tests for ingestion/load_batch.py that need no Snowflake.

next_window() gets a fake cursor that answers its three queries. batch_selects() only
builds SQL, so its tests check the SQL text for the rules the incremental dbt models rely
on: no timestamp from the future, payments and deliveries only with their new order, and a
full copy of the small tables.
"""

from __future__ import annotations

import re
from datetime import date, datetime

import pytest

import load_batch

COLUMNS = {
    "orders": ["order_id", "store_id", "order_amount", *load_batch.TS_COLUMNS],
    "payments": ["payment_id", "payment_order_id", "payment_amount"],
    "deliveries": ["delivery_id", "delivery_order_id", "driver_id"],
    **{table: [load_batch.PRIMARY_KEYS[table], "name"] for table in load_batch.FULL_COPY},
}


class FakeCursor:
    """Answers next_window()'s queries: the last cut-off, the first order day, the latest timestamp."""

    def __init__(self, last_end=None, first_day=None, latest=None):
        self.answers = {"max(window_end)": last_end, "::date": first_day, "greatest_ignore_nulls": latest}
        self.row = None

    def execute(self, sql, params=None):
        self.row = next(value for key, value in self.answers.items() if key in sql)
        return self

    def fetchone(self):
        return (self.row,)


# --- next_window -------------------------------------------------------------------


def test_first_batch_starts_at_midnight_of_the_first_order_day():
    cur = FakeCursor(first_day=date(2021, 1, 1), latest=datetime(2021, 5, 7, 12))
    start, end = load_batch.next_window(cur, until=None, days=3, log_exists=False)
    assert start == datetime(2021, 1, 1)
    assert end == datetime(2021, 1, 4)


def test_next_batch_starts_where_the_last_one_ended():
    cur = FakeCursor(last_end=datetime(2021, 3, 1), latest=datetime(2021, 5, 7, 12))
    assert load_batch.next_window(cur, until=None, days=3, log_exists=True) == (
        datetime(2021, 3, 1),
        datetime(2021, 3, 4),
    )


def test_until_includes_the_whole_day():
    cur = FakeCursor(last_end=datetime(2021, 3, 1), latest=datetime(2021, 5, 7, 12))
    _, end = load_batch.next_window(cur, until=date(2021, 3, 31), days=3, log_exists=True)
    assert end == datetime(2021, 4, 1)  # exclusive: midnight after the --until day


def test_until_not_after_the_last_cut_off_stops():
    cur = FakeCursor(last_end=datetime(2021, 3, 1), latest=datetime(2021, 5, 7, 12))
    with pytest.raises(SystemExit, match="not after the last cut-off"):
        load_batch.next_window(cur, until=date(2021, 2, 27), days=3, log_exists=True)


def test_nothing_left_once_the_cut_off_passes_every_timestamp():
    cur = FakeCursor(last_end=datetime(2021, 5, 8), latest=datetime(2021, 5, 7, 12))
    assert load_batch.next_window(cur, until=None, days=3, log_exists=True) is None


def test_a_batch_may_still_start_on_the_last_timestamp_day():
    # the last finished times (late updates) still need one batch to arrive
    cur = FakeCursor(last_end=datetime(2021, 5, 7), latest=datetime(2021, 5, 7, 12))
    assert load_batch.next_window(cur, until=None, days=3, log_exists=True) is not None


# --- batch_selects -----------------------------------------------------------------


@pytest.fixture
def selects():
    return load_batch.batch_selects(COLUMNS)


def test_every_table_gets_a_select(selects):
    assert set(selects) == set(load_batch.PRIMARY_KEYS)


def test_orders_hide_timestamps_from_the_future(selects):
    # a stage at or after the cut-off hasn't happened yet: sent as null, filled by a later batch
    for column in load_batch.TS_COLUMNS:
        pattern = rf"iff\(to_timestamp_ntz\({column}, '[^']+'\) < %\(window_end\)s, {column}, null\) as {column}"
        assert re.search(pattern, selects["orders"]), column


def test_orders_keep_other_columns_as_they_are(selects):
    select_list = selects["orders"].split("from")[0]
    assert re.search(r"\border_amount\b(?!\))", select_list)
    assert "iff(order_amount" not in select_list


def test_orders_are_created_before_the_cut_off_and_changed_in_the_window(selects):
    sql = selects["orders"]
    assert re.search(r"to_timestamp_ntz\(order_moment_created, '[^']+'\) < %\(window_end\)s", sql)
    # any lifecycle stage inside the window makes the order part of the batch (new or update)
    for column in load_batch.TS_COLUMNS:
        assert re.search(
            rf"\(to_timestamp_ntz\({column}, '[^']+'\) >= %\(window_start\)s and "
            rf"to_timestamp_ntz\({column}, '[^']+'\) < %\(window_end\)s\)",
            sql,
        ), column


@pytest.mark.parametrize("table", ["payments", "deliveries"])
def test_payments_and_deliveries_come_only_with_a_new_order(selects, table):
    sql = selects[table]
    key = load_batch.CHILD_ORDER_KEY[table]
    assert re.search(rf"where {key} in \(\s*select order_id from", sql)
    assert "order_moment_created, " in sql and ">= %(window_start)s" in sql and "< %(window_end)s" in sql


@pytest.mark.parametrize("table", load_batch.FULL_COPY)
def test_small_tables_are_copied_whole(selects, table):
    assert selects[table] == f"select {', '.join(COLUMNS[table])} from {load_batch.SOURCE}.{table}"


# --- PII tags ----------------------------------------------------------------------


def test_every_pii_column_is_tagged_with_an_allowed_value():
    from utils.pii_tags import DRIVERS_PII_COLUMNS, tag_pii_columns_sql

    allowed = {"name", "email", "phone", "cpf", "birth_date", "payment_credential"}  # snowflake/10_masking.sql
    assert set(DRIVERS_PII_COLUMNS.values()) <= allowed
    assert DRIVERS_PII_COLUMNS["driver_pix_key"] == "payment_credential"  # TRANSFORMER must never read it

    sql = tag_pii_columns_sql("raw.delivery_center.drivers_pii")
    for column, value in DRIVERS_PII_COLUMNS.items():
        assert f"column {column} set tag admin.policies.pii_source = '{value}'" in sql
