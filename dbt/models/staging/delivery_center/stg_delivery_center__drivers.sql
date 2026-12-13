-- One row per driver, from the latest full copy in RAW. No personal data here:
-- that is in stg_delivery_center__drivers_pii.

with

source as (
    select * from {{ source('delivery_center', 'drivers') }}
),

deduplicated as (
    select *
    from source
    qualify row_number() over (partition by driver_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        driver_id::integer as driver_id,

        -- attributes
        driver_modal,
        driver_type,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
