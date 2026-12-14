-- fct_orders must hold every staging order exactly once with the same total amount:
-- no order lost, none doubled by a join (fan-out) [B2]. Returns a row only on a mismatch.

with

staging as (
    select
        count(*) as order_count,
        sum(order_amount) as order_amount
    from {{ ref('stg_delivery_center__orders') }}
),

fact as (
    select
        count(*) as order_count,
        sum(order_amount) as order_amount
    from {{ ref('fct_orders') }}
)

select
    staging.order_count as staging_order_count,
    fact.order_count as fact_order_count,
    staging.order_amount as staging_order_amount,
    fact.order_amount as fact_order_amount
from staging
cross join fact
where
    staging.order_count != fact.order_count
    or staging.order_amount != fact.order_amount
