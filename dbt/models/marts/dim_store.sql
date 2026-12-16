-- One row per store, with its hub (a shopping mall) flattened in: the source chain
-- stores -> hubs is snowflaked, so BI would need two joins to get a store's city.
-- Geography is the hub's, not the store's own coordinates [E1].
-- partner_tier groups stores by how much they sell through Delivery Center, so the margin
-- and the commission can differ by tier [A9]. Static: one tier per store over the whole
-- data period, not month by month.

with

stores as (
    select * from {{ ref('stg_delivery_center__stores') }}
),

hubs as (
    select * from {{ ref('stg_delivery_center__hubs') }}
),

-- headline orders per store and the months it was active in: months the data covers from
-- their first day only, so the 3 local hours of 2020-12-31 are not a month [C6]
store_volume as (
    select
        store_id,
        count(*) as headline_order_count,
        count(distinct date_trunc('month', order_date)) as active_month_count,
        count(*) / count(distinct date_trunc('month', order_date)) as avg_monthly_orders
    from {{ ref('fct_order_margin') }}
    where
        is_in_headline_metric
        and date_trunc('month', order_date) >= '{{ var("date_spine_start") }}'::date
    group by store_id
),

-- the store's first order of any status: when it started with Delivery Center, so a
-- forecast can give new stores introductory terms
store_first_order as (
    select
        store_id,
        min(order_date) as first_order_date
    from {{ ref('fct_order_margin') }}
    group by store_id
),

final as (
    select
        -- ids
        stores.store_id,
        stores.hub_id,

        -- store
        stores.store_name,
        stores.store_segment,
        stores.store_plan_price,  -- BRL, assumed monthly; not part of the per-order margin [A5]

        -- volume through Delivery Center and the partner tier it gives [A9]
        coalesce(store_volume.headline_order_count, 0) as headline_order_count,
        coalesce(store_volume.active_month_count, 0) as active_month_count,
        cast(coalesce(store_volume.avg_monthly_orders, 0) as number(12, 1)) as avg_monthly_orders,
        case
            when
                coalesce(store_volume.avg_monthly_orders, 0)
                >= {{ var('partner_tier_gold_min_monthly_orders') }}
                then 'gold'
            when
                coalesce(store_volume.avg_monthly_orders, 0)
                >= {{ var('partner_tier_silver_min_monthly_orders') }}
                then 'silver'
            else 'bronze'
        end as partner_tier,
        store_first_order.first_order_date,

        -- hub
        hubs.hub_name,
        hubs.hub_city,
        hubs.hub_state,
        hubs.hub_latitude,
        hubs.hub_longitude
    from stores
    inner join hubs  -- every store has a hub (relationships test in staging)
        on stores.hub_id = hubs.hub_id
    left join store_volume  -- stores with no headline order: 0 orders, bronze
        on stores.store_id = store_volume.store_id
    left join store_first_order  -- stores with no order: null
        on stores.store_id = store_first_order.store_id
)

select * from final
