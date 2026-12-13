-- One row per payment. An order can be paid in several parts [G1].
-- Staging only cleans: dedupe, rename, cast, null fee -> 0. Business rules (PAID only,
-- sum per order before joining orders) come later, in intermediate [A6, B2].

with

source as (
    select * from {{ source('delivery_center', 'payments') }}
),

deduplicated as (
    -- RAW is append-only and the loader sends ~1% of rows twice: keep the latest copy per key
    select *
    from source
    qualify row_number() over (partition by payment_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        payment_id::integer as payment_id,
        payment_order_id::integer as order_id,  -- same key as orders.order_id [B1]

        -- measures
        payment_amount::number(12, 2) as payment_amount,
        coalesce(payment_fee::number(12, 2), 0) as payment_fee,

        -- categories
        iff(payment_fee::number(12, 2) is null, true, false) as is_missing_payment_fee,
        payment_method,
        payment_status,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
