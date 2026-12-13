-- One row per delivery trip. An order can have several trips [G2, B3].
-- Staging only cleans: dedupe, rename, cast. Business rules (unknown driver -1,
-- the order's driver, distance > 50 km) come later, in intermediate.

with

source as (
    select * from {{ source('delivery_center', 'deliveries') }}
),

deduplicated as (
    -- RAW is append-only and the loader sends ~1% of rows twice: keep the latest copy per key
    select *
    from source
    qualify row_number() over (partition by delivery_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        delivery_id::integer as delivery_id,
        delivery_order_id::integer as order_id,  -- same key as orders.order_id [B1]
        driver_id::integer as driver_id,          -- null on 4.2% of trips [R1]

        -- measures
        delivery_distance_meters::integer as delivery_distance_meters,

        -- categories
        delivery_status,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
