"""Profile the raw Delivery Center CSVs and write a Markdown report.

Every column is read as text first. That way format problems (bad dates, stray
spaces, non-numeric values) show up in the report instead of being silently
"fixed" by pandas type inference. Numbers and dates are converted only inside
the checks that need them.
"""

from __future__ import annotations

import argparse
import numbers
from itertools import pairwise
from pathlib import Path

import pandas as pd

REPO_ROOT = Path(__file__).resolve().parents[1]

# file name (without .csv) -> primary key column
TABLES = {
    "orders": "order_id",
    "payments": "payment_id",
    "deliveries": "delivery_id",
    "drivers": "driver_id",
    "stores": "store_id",
    "hubs": "hub_id",
    "channels": "channel_id",
}

# (child table, child column, parent table, parent column)
FOREIGN_KEYS = [
    ("orders", "store_id", "stores", "store_id"),
    ("orders", "channel_id", "channels", "channel_id"),
    ("stores", "hub_id", "hubs", "hub_id"),
    ("deliveries", "driver_id", "drivers", "driver_id"),
    ("payments", "payment_order_id", "orders", "payment_order_id"),
    ("deliveries", "delivery_order_id", "orders", "delivery_order_id"),
]

TS_FORMAT = "%m/%d/%Y %I:%M:%S %p"  # e.g. 1/1/2021 12:01:36 AM
LIFECYCLE = [
    "created", "accepted", "ready", "collected",
    "in_expedition", "delivering", "delivered", "finished",
]
METRIC_COLS = [
    "order_metric_collected_time", "order_metric_paused_time",
    "order_metric_production_time", "order_metric_walking_time",
    "order_metric_expediton_speed_time", "order_metric_transit_time",
    "order_metric_cycle_time",
]
# Rough bounding box of Brazil, to catch swapped or zeroed coordinates.
BRAZIL_LAT = (-34.0, 6.0)
BRAZIL_LON = (-74.0, -34.0)
LOW_CARDINALITY = 15  # list every value for columns with at most this many


# --------------------------------------------------------------------------- helpers

def fmt(value) -> str:
    """Format a cell for a Markdown table."""
    if value is None or (isinstance(value, float) and pd.isna(value)):
        return ""
    if isinstance(value, bool):
        return str(value)
    if isinstance(value, numbers.Integral):
        return f"{int(value):,}"
    if isinstance(value, numbers.Real):
        return f"{float(value):,.2f}"
    return str(value).replace("|", "\\|")


def pct(part, whole) -> str:
    return f"{100 * part / whole:.2f}%" if whole else "n/a"


def num(series: pd.Series) -> pd.Series:
    """Text -> number; anything unparseable becomes NaN."""
    return pd.to_numeric(series, errors="coerce")


def ts(series: pd.Series) -> pd.Series:
    """Text -> timestamp using the source's US 12-hour format."""
    return pd.to_datetime(series, format=TS_FORMAT, errors="coerce")


class Report:
    """Collects Markdown lines."""

    def __init__(self) -> None:
        self.lines: list[str] = []

    def h(self, level: int, text: str) -> None:
        self.lines += ["", "#" * level + " " + text, ""]

    def p(self, text: str) -> None:
        self.lines += [text, ""]

    def table(self, headers: list[str], rows: list[list]) -> None:
        self.lines.append("| " + " | ".join(headers) + " |")
        self.lines.append("|" + "|".join("---" for _ in headers) + "|")
        for row in rows:
            self.lines.append("| " + " | ".join(fmt(v) for v in row) + " |")
        self.lines.append("")

    def text(self) -> str:
        return "\n".join(self.lines).strip() + "\n"


# --------------------------------------------------------------------------- loading

def detect_encoding(path: Path) -> str:
    try:
        path.read_bytes().decode("utf-8")
        return "utf-8"
    except UnicodeDecodeError:
        return "latin-1"


def load(data_dir: Path) -> tuple[dict[str, pd.DataFrame], dict[str, str]]:
    frames, encodings = {}, {}
    for name in TABLES:
        path = data_dir / f"{name}.csv"
        encodings[name] = detect_encoding(path)
        frames[name] = pd.read_csv(
            path, dtype=str, keep_default_na=False, na_values=[""],
            encoding=encodings[name],
        )
    return frames, encodings


# --------------------------------------------------------------------------- sections

def overview(r: Report, dfs, encodings) -> None:
    r.h(2, "1. File overview")
    rows = []
    for name, pk in TABLES.items():
        df = dfs[name]
        rows.append([
            f"{name}.csv", len(df), df.shape[1], encodings[name],
            int(df.duplicated().sum()),
            int(df[pk].duplicated().sum()),
            int(df[pk].isna().sum()),
        ])
    r.table(["file", "rows", "columns", "encoding", "exact duplicate rows",
             "duplicate PK", "null PK"], rows)


def column_profile(r: Report, dfs) -> None:
    r.h(2, "2. Column profile")
    r.p("`numeric?` = every non-empty value parses as a number. "
        "`whitespace` = values with leading/trailing spaces.")
    for name in TABLES:
        df = dfs[name]
        r.h(3, name)
        rows, small = [], []
        for col in df.columns:
            s = df[col]
            filled = s.dropna()
            n = num(filled)
            is_numeric = len(filled) > 0 and n.notna().all()
            rows.append([
                col,
                int(s.isna().sum()), pct(s.isna().sum(), len(s)),
                int(filled.nunique()),
                "yes" if is_numeric else "no",
                n.min() if is_numeric else "",
                n.max() if is_numeric else "",
                int((filled != filled.str.strip()).sum()),
            ])
            if not is_numeric and 0 < filled.nunique() <= LOW_CARDINALITY:
                counts = filled.value_counts()
                small.append((col, ", ".join(f"`{v}` ({c:,})" for v, c in counts.items())))
        r.table(["column", "nulls", "null %", "distinct", "numeric?", "min", "max",
                 "whitespace"], rows)
        for col, values in small:
            r.p(f"- **{col}** values: {values}")


def referential_integrity(r: Report, dfs) -> None:
    r.h(2, "3. Referential integrity")
    r.p("Orphans = non-null child keys with no matching parent row. "
        "Unreferenced = parent rows that no child row points to.")
    rows = []
    for child, ccol, parent, pcol in FOREIGN_KEYS:
        child_keys = dfs[child][ccol].dropna()
        parent_keys = set(dfs[parent][pcol].dropna())
        orphans = child_keys[~child_keys.isin(parent_keys)]
        unreferenced = len(parent_keys - set(child_keys))
        rows.append([
            f"{child}.{ccol} → {parent}.{pcol}",
            int(dfs[child][ccol].isna().sum()),
            len(orphans), orphans.nunique(), pct(len(orphans), len(child_keys)),
            unreferenced,
        ])
    r.table(["relationship", "null child keys", "orphan rows", "distinct orphan keys",
             "orphan %", "unreferenced parents"], rows)


def order_keys(r: Report, orders: pd.DataFrame) -> None:
    r.h(2, "4. Order keys")
    r.p("Payments and deliveries join to orders through `payment_order_id` and "
        "`delivery_order_id`, not `order_id`. Are they the same value, and unique?")
    total = len(orders)
    rows = [
        ["payment_order_id = order_id",
         int((orders.payment_order_id == orders.order_id).sum())],
        ["delivery_order_id = order_id",
         int((orders.delivery_order_id == orders.order_id).sum())],
        ["payment_order_id = delivery_order_id",
         int((orders.payment_order_id == orders.delivery_order_id).sum())],
    ]
    r.table(["check", "rows true", "share"], [[c, v, pct(v, total)] for c, v in rows])
    rows = []
    for col in ["payment_order_id", "delivery_order_id"]:
        dup = orders[col].dropna()
        dup = dup[dup.duplicated(keep=False)]
        rows.append([col, dup.nunique(), len(dup)])
    r.table(["column", "values shared by >1 order", "orders involved"], rows)


def child_cardinality(r: Report, dfs) -> None:
    r.h(2, "5. Payments and deliveries per order (fan-out)")
    orders = dfs["orders"]
    for child, key, label in [("payments", "payment_order_id", "payments"),
                              ("deliveries", "delivery_order_id", "deliveries")]:
        counts = dfs[child].groupby(key).size()
        per_order = orders[key].map(counts).fillna(0).astype(int)
        dist = per_order.value_counts().sort_index()
        r.h(3, f"{label} per order")
        r.table([f"{label} per order", "orders", "share"],
                [[k, int(v), pct(v, len(orders))] for k, v in dist.items()])
        by_status = (pd.DataFrame({"status": orders.order_status, "n": per_order})
                     .groupby("status")["n"]
                     .agg(orders="size", zero=lambda s: int((s == 0).sum()),
                          multi=lambda s: int((s > 1).sum()), max="max"))
        r.table(["order_status", "orders", f"with 0 {label}", f"with >1 {label}",
                 f"max {label}"],
                [[i, *row] for i, row in by_status.iterrows()])

    multi = dfs["payments"].groupby("payment_order_id").filter(lambda g: len(g) > 1)
    combos = (multi.sort_values("payment_method")
              .groupby("payment_order_id")["payment_method"]
              .agg(lambda s: " + ".join(s)).value_counts().head(10))
    r.p("Most common payment-method combinations on orders with more than one payment:")
    r.table(["methods", "orders"], [[k, int(v)] for k, v in combos.items()])

    d = dfs["deliveries"]
    multi_d = d[d.delivery_order_id.duplicated(keep=False)]
    if len(multi_d):
        same_driver = multi_d.groupby("delivery_order_id")["driver_id"].nunique()
        status_combo = (multi_d.sort_values("delivery_status")
                        .groupby("delivery_order_id")["delivery_status"]
                        .agg(lambda s: " + ".join(s)).value_counts().head(10))
        r.p(f"Orders with >1 delivery: {multi_d.delivery_order_id.nunique():,}. "
            f"Of those, {int((same_driver <= 1).sum()):,} have a single (or no) driver "
            f"and {int((same_driver > 1).sum()):,} have several drivers.")
        r.table(["delivery statuses", "orders"], [[k, int(v)] for k, v in status_combo.items()])


def timestamps(r: Report, orders: pd.DataFrame) -> pd.DataFrame:
    r.h(2, "6. Order timestamps")
    cols = [f"order_moment_{s}" for s in LIFECYCLE]
    parsed = pd.DataFrame({c: ts(orders[c]) for c in cols})

    rows = []
    for c in cols:
        filled = orders[c].notna()
        failed = filled & parsed[c].isna()
        rows.append([c, int(filled.sum()), int(failed.sum()),
                     parsed[c].min(), parsed[c].max()])
    r.table(["column", "non-null", f"fails format `{TS_FORMAT}`", "min", "max"],
            [[a, b, c, str(d), str(e)] for a, b, c, d, e in rows])

    r.h(3, "Null share of each lifecycle timestamp by order status")
    nulls = parsed.isna().groupby(orders.order_status).mean().mul(100).round(1)
    r.table(["order_status", "orders", *LIFECYCLE],
            [[s, int((orders.order_status == s).sum()), *[f"{v}%" for v in row]]
             for s, row in nulls.iterrows()])

    r.h(3, "Out-of-order timestamps")
    r.p("Rows where a later stage is earlier than the stage before it (both non-null).")
    rows = []
    for a, b in pairwise(LIFECYCLE):
        x, y = parsed[f"order_moment_{a}"], parsed[f"order_moment_{b}"]
        both = x.notna() & y.notna()
        bad = both & (y < x)
        rows.append([f"{b} < {a}", int(both.sum()), int(bad.sum()), pct(bad.sum(), both.sum())])
    x, y = parsed.order_moment_created, parsed.order_moment_finished
    both = x.notna() & y.notna()
    bad = both & (y < x)
    rows.append(["finished < created", int(both.sum()), int(bad.sum()), pct(bad.sum(), both.sum())])
    r.table(["check", "rows compared", "violations", "share"], rows)

    r.h(3, "Lifecycle gaps")
    r.p("A stage is filled but an earlier stage is empty.")
    rows = []
    for i, stage in enumerate(LIFECYCLE[1:], start=1):
        filled = parsed[f"order_moment_{stage}"].notna()
        for earlier in LIFECYCLE[:i]:
            gap = filled & parsed[f"order_moment_{earlier}"].isna()
            if gap.any():
                rows.append([f"{stage} filled, {earlier} empty", int(gap.sum())])
    r.table(["pattern", "rows"], rows or [["none", 0]])

    r.h(3, "Created-date parts vs `order_moment_created`")
    created = parsed.order_moment_created
    rows = []
    for part, attr in [("year", "year"), ("month", "month"), ("day", "day"),
                       ("hour", "hour"), ("minute", "minute")]:
        col = num(orders[f"order_created_{part}"])
        mismatch = created.notna() & (col != getattr(created.dt, attr))
        rows.append([f"order_created_{part}", int(mismatch.sum())])
    r.table(["column", "rows that disagree"], rows)

    r.h(3, "Daily order volume")
    per_day = created.dt.date.value_counts().sort_index()
    full_range = pd.date_range(per_day.index.min(), per_day.index.max(), freq="D").date
    missing = sorted(set(full_range) - set(per_day.index))
    r.table(["first day", "last day", "days", "days with no orders",
             "min/day", "median/day", "max/day"],
            [[str(per_day.index.min()), str(per_day.index.max()), len(full_range),
              len(missing), int(per_day.min()), float(per_day.median()), int(per_day.max())]])
    if missing:
        r.p("Days with no orders: " + ", ".join(str(d) for d in missing))
    monthly = created.dt.to_period("M").value_counts().sort_index()
    r.table(["month", "orders"], [[str(k), int(v)] for k, v in monthly.items()])
    return parsed


def duration_metrics(r: Report, orders: pd.DataFrame, parsed: pd.DataFrame) -> None:
    r.h(2, "7. Pre-computed duration metrics")
    rows = []
    for c in METRIC_COLS:
        v = num(orders[c])
        rows.append([c, int(v.notna().sum()), int((v < 0).sum()), v.min(), v.median(),
                     v.quantile(0.99), v.max()])
    r.table(["column", "non-null", "negative", "min", "median", "p99", "max"], rows)

    computed = (parsed.order_moment_finished - parsed.order_moment_created).dt.total_seconds() / 60
    cycle = num(orders.order_metric_cycle_time)
    both = computed.notna() & cycle.notna()
    close = both & ((computed - cycle).abs() <= 1)
    r.p(f"`order_metric_cycle_time` vs minutes from created to finished: compared "
        f"{int(both.sum()):,} rows, {int(close.sum()):,} ({pct(close.sum(), both.sum())}) "
        f"agree within 1 minute. Median computed: {computed[both].median():,.1f} min, "
        f"median column: {cycle[both].median():,.1f}.")


def money(r: Report, dfs) -> None:
    r.h(2, "8. Money columns")
    o, p = dfs["orders"], dfs["payments"]
    amount, fee, cost = num(o.order_amount), num(o.order_delivery_fee), num(o.order_delivery_cost)

    r.h(3, "Orders")
    rows = []
    for label, v in [("order_amount", amount), ("order_delivery_fee", fee),
                     ("order_delivery_cost", cost)]:
        rows.append([label, int(v.isna().sum()), int((v < 0).sum()), int((v == 0).sum()),
                     v.min(), v.median(), v.quantile(0.99), v.max()])
    r.table(["column", "null", "negative", "zero", "min", "median", "p99", "max"], rows)

    by_status = pd.DataFrame({
        "status": o.order_status,
        "fee_zero": fee == 0, "cost_null": cost.isna(), "cost_zero": cost == 0,
        "fee_lt_cost": fee < cost,
    }).groupby("status").mean().mul(100).round(1)
    r.p("Share of orders per status:")
    r.table(["order_status", "delivery_fee = 0", "delivery_cost null",
             "delivery_cost = 0", "delivery_fee < delivery_cost"],
            [[s, *[f"{v}%" for v in row]] for s, row in by_status.iterrows()])

    r.h(3, "Payments")
    pay_amount, pay_fee = num(p.payment_amount), num(p.payment_fee)
    rows = []
    for label, v in [("payment_amount", pay_amount), ("payment_fee", pay_fee)]:
        rows.append([label, int(v.isna().sum()), int((v < 0).sum()), int((v == 0).sum()),
                     v.min(), v.median(), v.quantile(0.99), v.max()])
    r.table(["column", "null", "negative", "zero", "min", "median", "p99", "max"], rows)
    r.p(f"Payments where fee > amount: {int((pay_fee > pay_amount).sum()):,}.")

    fee_rate = (pay_fee / pay_amount).where(pay_amount > 0)
    by_method = (pd.DataFrame({"method": p.payment_method, "amount": pay_amount,
                               "fee": pay_fee, "rate": fee_rate})
                 .groupby("method")
                 .agg(payments=("amount", "size"), total_amount=("amount", "sum"),
                      total_fee=("fee", "sum"), median_fee_rate=("rate", "median"))
                 .sort_values("payments", ascending=False))
    r.table(["payment_method", "payments", "total amount", "total fee", "median fee / amount"],
            [[m, int(row.payments), row.total_amount, row.total_fee,
              f"{100 * row.median_fee_rate:.2f}%" if pd.notna(row.median_fee_rate) else ""]
             for m, row in by_method.iterrows()])

    r.h(3, "Do payments add up to the order?")
    r.p("Sum of payments per `payment_order_id` compared with the order. "
        "Match = within 0.01.")
    paid_all = pay_amount.groupby(p.payment_order_id).sum()
    paid_only = pay_amount.where(p.payment_status == "PAID").groupby(p.payment_order_id).sum()
    rows = []
    for status in ["ALL"] + sorted(o.order_status.dropna().unique()):
        mask = o.payment_order_id.isin(paid_all.index)
        if status != "ALL":
            mask &= o.order_status == status
        sub = o[mask]
        total_all = sub.payment_order_id.map(paid_all)
        total_paid = sub.payment_order_id.map(paid_only).fillna(0)
        amt, dfee = amount[mask], fee[mask]
        rows.append([
            status, len(sub),
            pct(((total_all - amt).abs() <= 0.01).sum(), len(sub)),
            pct(((total_all - amt - dfee).abs() <= 0.01).sum(), len(sub)),
            pct(((total_paid - amt - dfee).abs() <= 0.01).sum(), len(sub)),
        ])
    r.table(["order_status", "orders with payments", "all payments = amount",
             "all payments = amount + delivery fee",
             "PAID payments = amount + delivery fee"], rows)


def deliveries_and_geo(r: Report, dfs) -> None:
    r.h(2, "9. Deliveries")
    d = dfs["deliveries"]
    dist = num(d.delivery_distance_meters)
    r.table(["metric", "value"], [
        ["null driver_id", int(d.driver_id.isna().sum())],
        ["null driver_id with status DELIVERED",
         int((d.driver_id.isna() & (d.delivery_status == "DELIVERED")).sum())],
        ["distance null", int(dist.isna().sum())],
        ["distance = 0", int((dist == 0).sum())],
        ["distance > 50 km", int((dist > 50_000).sum())],
        ["distance median (m)", float(dist.median())],
        ["distance p99 (m)", float(dist.quantile(0.99))],
        ["distance max (m)", float(dist.max())],
    ])

    o = dfs["orders"]
    delivered = d[d.delivery_status == "DELIVERED"].delivery_order_id
    finished = o[o.order_status == "FINISHED"]
    canceled = o[o.order_status == "CANCELED"]
    r.table(["cross-check", "orders"], [
        ["FINISHED orders with no DELIVERED delivery",
         int((~finished.delivery_order_id.isin(set(delivered))).sum())],
        ["CANCELED orders with a DELIVERED delivery",
         int(canceled.delivery_order_id.isin(set(delivered)).sum())],
    ])

    r.h(2, "10. Stores, hubs and geography")
    s, h = dfs["stores"], dfs["hubs"]
    rows = []
    for name, df, lat_col, lon_col in [("stores", s, "store_latitude", "store_longitude"),
                                       ("hubs", h, "hub_latitude", "hub_longitude")]:
        lat, lon = num(df[lat_col]), num(df[lon_col])
        has = lat.notna() & lon.notna()
        outside = has & ~(lat.between(*BRAZIL_LAT) & lon.between(*BRAZIL_LON))
        rows.append([name, len(df), int((~has).sum()), int(outside.sum())])
    r.table(["table", "rows", "missing coordinates", "outside Brazil"], rows)

    name_clean = s.store_name.str.strip().str.upper()
    r.table(["metric", "value"], [
        ["store names with leading/trailing spaces",
         int((s.store_name != s.store_name.str.strip()).sum())],
        ["store names shared by >1 store_id (after trim + upper)",
         int(name_clean[name_clean.duplicated(keep=False)].nunique())],
        ["stores sharing exact coordinates with another store",
         int(s.dropna(subset=["store_latitude", "store_longitude"])
             .duplicated(subset=["store_latitude", "store_longitude"], keep=False).sum())],
        ["store_plan_price null", int(s.store_plan_price.isna().sum())],
        ["stores with no orders",
         int((~s.store_id.isin(set(o.store_id.dropna()))).sum())],
    ])


# --------------------------------------------------------------------------- main

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data-dir", type=Path, default=REPO_ROOT / "data",
                        help="folder with the Kaggle CSVs (default: data)")
    parser.add_argument("--out", type=Path,
                        default=REPO_ROOT / "docs" / "profiling" / "profiling_report.md",
                        help="report path (default: docs/profiling/profiling_report.md)")
    args = parser.parse_args()

    dfs, encodings = load(args.data_dir)

    r = Report()
    r.h(1, "Profiling report: Delivery Center raw CSVs")
    r.p("Generated by `ingestion/profile_csvs.py`. Facts only; the interpretation "
        "and decisions are in [data_issues.md](data_issues.md).")
    overview(r, dfs, encodings)
    column_profile(r, dfs)
    referential_integrity(r, dfs)
    order_keys(r, dfs["orders"])
    child_cardinality(r, dfs)
    parsed = timestamps(r, dfs["orders"])
    duration_metrics(r, dfs["orders"], parsed)
    money(r, dfs)
    deliveries_and_geo(r, dfs)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(r.text(), encoding="utf-8")
    print(f"Wrote {args.out}")


if __name__ == "__main__":
    main()
