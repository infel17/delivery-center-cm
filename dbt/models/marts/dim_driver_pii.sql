{{
    config(
        schema='pii',
        post_hook="{{ apply_masking_policies() }}",
        grants={'select': ['reporter']} if target.name == 'prod' else {}
    )
}}

-- One row per driver: SYNTHETIC personal data (Faker) for the governance demo [F3].
-- Built in its own schema, PII, not in MARTS: REPORTER gets every table in MARTS through
-- future grants, which would expose this one before its masks are on.
-- Here REPORTER gets SELECT from dbt (grants above), and dbt applies grants after the
-- post-hook has attached the masking policies (snowflake/10_masking.sql): REPORTER sees
-- name, phone and CPF masked, HR_ADMIN sees them as they are.
-- Birth date is generalised to an age band; the email is already a salted hash; the PIX
-- key never left RAW. No row for the unknown driver -1: there is no person behind it.

with

drivers_pii as (
    select * from {{ ref('stg_delivery_center__drivers_pii') }}
),

aged as (
    select
        *,
        -- full years today; datediff('year') alone counts calendar-year boundaries,
        -- so subtract one if this year's birthday hasn't come yet
        datediff('year', driver_birth_date, current_date())
        - iff(
            dateadd('year', datediff('year', driver_birth_date, current_date()), driver_birth_date)
            > current_date(),
            1,
            0
        ) as driver_age
    from drivers_pii
),

final as (
    select
        driver_id,
        driver_full_name,
        driver_email_hash,
        driver_phone,
        driver_cpf,
        case
            when driver_age is null then null
            when driver_age < 25 then '18-24'
            when driver_age < 35 then '25-34'
            when driver_age < 45 then '35-44'
            when driver_age < 55 then '45-54'
            else '55+'
        end as driver_age_band
    from aged
)

select * from final
