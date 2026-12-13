-- One row per store, from the latest full copy in RAW (the loader re-sends small tables every batch).
-- Geography comes from the hub, not from the store's own coordinates [E1].

with

source as (
    select * from {{ source('delivery_center', 'stores') }}
),

deduplicated as (
    select *
    from source
    qualify row_number() over (partition by store_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        store_id::integer as store_id,
        hub_id::integer as hub_id,

        -- attributes
        trim(store_name) as store_name,  -- 887 of 951 names have trailing spaces [S2]
        store_segment,

        -- money, BRL: subscription price, assumed monthly [A5]
        store_plan_price::number(12, 2) as store_plan_price,

        -- location
        store_latitude::float as store_latitude,
        store_longitude::float as store_longitude,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
