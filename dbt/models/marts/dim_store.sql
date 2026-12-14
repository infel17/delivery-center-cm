-- One row per store, with its hub (a shopping mall) flattened in: the source chain
-- stores -> hubs is snowflaked, so BI would need two joins to get a store's city.
-- Geography is the hub's, not the store's own coordinates [E1].

with

stores as (
    select * from {{ ref('stg_delivery_center__stores') }}
),

hubs as (
    select * from {{ ref('stg_delivery_center__hubs') }}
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

        -- hub
        hubs.hub_name,
        hubs.hub_city,
        hubs.hub_state,
        hubs.hub_latitude,
        hubs.hub_longitude
    from stores
    inner join hubs  -- every store has a hub (relationships test in staging)
        on stores.hub_id = hubs.hub_id
)

select * from final
