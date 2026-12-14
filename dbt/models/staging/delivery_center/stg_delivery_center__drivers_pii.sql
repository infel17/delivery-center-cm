{{ config(materialized='ephemeral') }}

-- One row per driver: SYNTHETIC personal data (Faker), for the governance demo only [F3].
-- Ephemeral: no view in STAGING (or in any dev or CI schema) holds the unmasked name, phone
-- and CPF. The query is inlined into dim_driver_pii, the only object with this data, and
-- its columns are masked.
-- Email -> salted hash: it can still be joined on, but not read. The PIX key (a payment
-- credential) never leaves RAW. Name, phone, CPF and birth date pass through for
-- dim_driver_pii, where only HR_ADMIN can read them.

with

source as (
    select * from {{ source('delivery_center', 'drivers_pii') }}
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

        -- personal data
        driver_full_name,
        {{ hash_pii('driver_email') }} as driver_email_hash,
        driver_phone,
        driver_cpf,
        driver_birth_date::date as driver_birth_date,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
