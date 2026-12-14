-- How the order_amount outlier threshold (var order_amount_outlier_threshold) was found
-- [D1, M1]. Order amounts are close to log-normal, so the IQR fence is taken on
-- ln(amount + 1); the classic fence on raw amounts would flag 22.7% of revenue.
-- Q3 + 3 x IQR is the "far out" fence: only extreme values, not big but normal orders.
-- On the full snapshot (all 4 months in RAW) this returns 3382.66; on fewer batches the
-- number differs slightly. Run: dbt show --select order_amount_outlier_threshold

with

finished as (
    select order_amount
    from {{ ref('stg_delivery_center__orders') }}
    where order_status = 'FINISHED'
),

quartiles as (
    select
        percentile_cont(0.25) within group (order by ln(order_amount + 1)) as q1,
        percentile_cont(0.75) within group (order by ln(order_amount + 1)) as q3
    from finished
),

fence as (
    select exp(q3 + 3 * (q3 - q1)) - 1 as threshold
    from quartiles
)

select
    round(fence.threshold, 2) as order_amount_outlier_threshold,
    count(*) as finished_orders,
    count_if(finished.order_amount > fence.threshold) as orders_above
from finished
cross join fence
group by fence.threshold
