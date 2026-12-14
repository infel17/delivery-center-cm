-- One row per order that has at least one payment: payments rolled up BEFORE any join
-- with orders. An order can have up to 9 payments [G1]; joining raw payments to orders
-- would repeat the order's amounts once per payment and inflate revenue [B2].
-- Only PAID payments count as money received, fees included [A6].

with

payments as (
    select * from {{ ref('stg_delivery_center__payments') }}
),

per_order as (
    select
        order_id,

        -- counts
        count(*) as payment_count,
        count_if(payment_status = 'PAID') as paid_payment_count,

        -- money received, BRL
        sum(iff(payment_status = 'PAID', payment_amount, 0)) as paid_amount,
        sum(iff(payment_status = 'PAID', payment_fee, 0)) as payment_fee,
        -- prepaid Delivery Center credit: a Delivery Center cost, not money received [K2]
        sum(iff(payment_status = 'PAID' and payment_method = 'VOUCHER_DC', payment_amount, 0))
            as voucher_dc_amount,

        -- money not received, reported separately [M6]
        sum(iff(payment_status = 'CHARGEBACK', payment_amount, 0)) as chargeback_amount,

        -- flags
        coalesce(boolor_agg(payment_status = 'PAID' and is_missing_payment_fee), false)
            as has_missing_payment_fee,

        -- audit: the latest load of any of the order's payments; fct_orders' watermark
        max(_loaded_at) as _loaded_at
    from payments
    group by order_id
)

select * from per_order
