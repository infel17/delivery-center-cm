-- One row per sales channel, from the latest full copy in RAW.

with

source as (
    select * from {{ source('delivery_center', 'channels') }}
),

deduplicated as (
    select *
    from source
    qualify row_number() over (partition by channel_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        channel_id::integer as channel_id,

        -- attributes
        channel_name,
        channel_type,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
