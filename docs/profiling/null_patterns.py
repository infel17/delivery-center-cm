"""Where do nulls concentrate? Read-only profiling of RAW_SOURCE (full snapshot).

For each column with nulls: null rate overall and by dimension; prints the groups whose
rate is far above the overall rate (lift) and how concentrated the nulls are in the top
stores / channels. Run from the repo root: python <this file>
"""
import sys

sys.path.insert(0, "ingestion")
from utils.snowflake_conn import connect_as_loader  # noqa: E402

S = "raw_source.delivery_center"
F = "'MM/DD/YYYY HH12:MI:SS AM'"


def local(col):
    return f"convert_timezone('UTC', 'America/Sao_Paulo', to_timestamp_ntz({col}, {F}))"


MOMENTS = ["accepted", "ready", "collected", "in_expedition", "delivering", "delivered", "finished"]

ORDERS = f"""
with pay as (
    select payment_order_id as order_id,
           max_by(payment_method, payment_amount::float) as main_payment_method
    from {S}.payments group by 1
),
dlv as (
    select delivery_order_id as order_id, count(*) as trips,
           max_by(d.driver_id, d.delivery_id::int) as last_driver
    from {S}.deliveries d group by 1
)
select
    o.order_status as status,
    h.hub_city as city,
    h.hub_name as hub,
    s.store_segment as segment,
    c.channel_type as channel_type,
    c.channel_name as channel,
    o.store_id as store,
    to_char({local('o.order_moment_created')}, 'YYYY-MM') as month,
    hour({local('o.order_moment_created')})::varchar as hour,
    coalesce(pay.main_payment_method, '(no payment)') as payment_method,
    case when dlv.order_id is null then 'no trip'
         when dlv.trips > 1 then 'several trips' else 'one trip' end as trips,
    coalesce(dr.driver_type, iff(dlv.order_id is null, '(no trip)', '(no driver)')) as driver_type,
    {", ".join(f"(o.order_moment_{m} is null) as null_{m}" for m in MOMENTS)},
    (o.order_delivery_cost is null) as null_delivery_cost
from {S}.orders o
join {S}.stores s on s.store_id = o.store_id
join {S}.hubs h on h.hub_id = s.hub_id
join {S}.channels c on c.channel_id = o.channel_id
left join pay on pay.order_id = o.order_id
left join dlv on dlv.order_id = o.order_id
left join {S}.drivers dr on dr.driver_id = dlv.last_driver
"""

DELIVERIES = f"""
select
    d.delivery_status as status,
    h.hub_city as city, h.hub_name as hub, s.store_segment as segment,
    c.channel_type as channel_type, c.channel_name as channel, o.store_id as store,
    o.order_status as order_status,
    to_char({local('o.order_moment_created')}, 'YYYY-MM') as month,
    (d.driver_id is null) as null_driver_id,
    (d.delivery_distance_meters is null) as null_distance
from {S}.deliveries d
join {S}.orders o on o.order_id = d.delivery_order_id
join {S}.stores s on s.store_id = o.store_id
join {S}.hubs h on h.hub_id = s.hub_id
join {S}.channels c on c.channel_id = o.channel_id
"""

PAYMENTS = f"""
select
    p.payment_method as method, p.payment_status as status,
    h.hub_city as city, c.channel_type as channel_type, c.channel_name as channel,
    o.store_id as store, o.order_status as order_status,
    to_char({local('o.order_moment_created')}, 'YYYY-MM') as month,
    (p.payment_fee is null) as null_payment_fee
from {S}.payments p
join {S}.orders o on o.order_id = p.payment_order_id
join {S}.stores s on s.store_id = o.store_id
join {S}.hubs h on h.hub_id = s.hub_id
join {S}.channels c on c.channel_id = o.channel_id
"""

STORES = f"""
select
    s.store_segment as segment, h.hub_city as city, h.hub_name as hub,
    coalesce(oc.orders, 0) as orders_bucket_src,
    case when oc.orders is null then 'no orders' when oc.orders < 30 then '< 30 orders'
         when oc.orders < 500 then '30-499 orders' else '500+ orders' end as orders_bucket,
    (s.store_plan_price is null) as null_plan_price,
    (s.store_latitude is null) as null_latitude
from {S}.stores s
join {S}.hubs h on h.hub_id = s.hub_id
left join (select store_id, count(*) as orders from {S}.orders group by 1) oc on oc.store_id = s.store_id
"""


def profile(cur, name, sql, flags, dims, where="true", min_n=200, min_lift=2.0):
    w = f"with _p as (select * from ({sql}) where {where}) "
    total = cur.execute(w + "select count(*) from _p").fetchone()[0]
    print(f"\n######## {name}  (rows: {total:,}, filter: {where})")
    for flag in flags:
        nulls = cur.execute(w + f"select count_if({flag}) from _p").fetchone()[0]
        if not nulls:
            print(f"\n== {flag}: 0 nulls")
            continue
        base = nulls / total
        print(f"\n== {flag}: {nulls:,} nulls, {base:.2%}")
        for dim in dims:
            rows = cur.execute(
                w + f"select {dim}::varchar, count(*), count_if({flag}) from _p group by 1"
            ).fetchall()
            hits = []
            for val, n, k in rows:
                rate = k / n
                if n >= min_n and rate >= base * min_lift and k >= 10:
                    hits.append((k / nulls, val, n, k, rate))
                if n >= min_n and base >= 0.02 and rate <= base / min_lift:
                    hits.append((-1, val, n, k, rate))
            if dim in ("store", "channel", "hub"):
                top = sorted(rows, key=lambda r: -r[2])[:3]
                share = sum(r[2] for r in top) / nulls
                rowshare = sum(r[1] for r in top) / total
                note = f"top-3 {dim}s hold {share:.0%} of nulls ({rowshare:.1%} of rows): " + ", ".join(
                    f"{v} {k}/{n}" for v, n, k in top)
            else:
                note = ""
            if hits or note:
                hi = [h for h in sorted(hits, key=lambda h: -h[0]) if h[0] >= 0][:5]
                lo = [h for h in hits if h[0] < 0][:3]
                parts = [f"{v}: {k:,}/{n:,} = {r:.1%} ({r / base:.1f}x)" for _, v, n, k, r in hi]
                parts += [f"LOW {v}: {k:,}/{n:,} = {r:.1%}" for _, v, n, k, r in lo]
                if parts or note:
                    print(f"  {dim:<15} " + ("; ".join(parts) if parts else "") + (f"\n  {'':<15} {note}" if note else ""))


def main():
    cur = connect_as_loader().cursor()
    odims = ["status", "city", "hub", "segment", "channel_type", "channel", "store", "month", "hour",
             "payment_method", "trips", "driver_type"]
    oflags = [f"null_{m}" for m in MOMENTS]
    profile(cur, "orders: lifecycle by status", ORDERS, oflags, ["status"], min_n=1)
    profile(cur, "orders: lifecycle, FINISHED only", ORDERS, oflags,
            [d for d in odims if d != "status"], where="status = 'FINISHED'")
    profile(cur, "orders: lifecycle, CANCELED only", ORDERS, ["null_accepted", "null_ready", "null_finished"],
            ["city", "segment", "channel_type", "channel", "payment_method", "trips", "month"],
            where="status = 'CANCELED'")
    profile(cur, "deliveries", DELIVERIES, ["null_driver_id", "null_distance"],
            ["status", "order_status", "city", "hub", "segment", "channel_type", "channel", "store", "month"],
            min_n=50)
    profile(cur, "payments", PAYMENTS, ["null_payment_fee"],
            ["method", "status", "order_status", "city", "channel_type", "channel", "store", "month"], min_n=20)
    profile(cur, "stores", STORES, ["null_plan_price", "null_latitude"],
            ["segment", "city", "hub", "orders_bucket"], min_n=10, min_lift=1.5)


if __name__ == "__main__":
    main()
