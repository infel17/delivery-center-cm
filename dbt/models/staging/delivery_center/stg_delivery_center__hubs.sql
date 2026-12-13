-- One row per hub (a shopping mall), from the latest full copy in RAW [E1].

with

source as (
    select * from {{ source('delivery_center', 'hubs') }}
),

deduplicated as (
    select *
    from source
    qualify row_number() over (partition by hub_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        hub_id::integer as hub_id,

        -- attributes
        hub_name,
        hub_city,
        hub_state,

        -- location
        hub_latitude::float as hub_latitude,
        hub_longitude::float as hub_longitude,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
