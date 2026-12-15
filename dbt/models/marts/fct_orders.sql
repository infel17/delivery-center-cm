{{
    config(
        materialized='incremental',
        unique_key='order_id',
        incremental_strategy='merge',
        on_schema_change='append_new_columns'
    )
}}

-- refs used only inside is_incremental(): declared here so dbt sees the dependency
-- depends_on: {{ ref('stg_delivery_center__payments') }}
-- depends_on: {{ ref('stg_delivery_center__deliveries') }}

-- One row per order: what happened to the order, cleaned, with no business estimates.
-- Accumulating snapshot: an order comes in when it is created and is updated in place
-- (merge on order_id) when a later batch brings its next stages, e.g. order_moment_finished.
-- Only facts live here: they only grow, so an incremental table keeps them right. Logic
-- that can change (delivery cost imputation, the margin, the headline-metric definition)
-- lives in fct_order_margin, a table rebuilt every run, so a change there never needs a
-- full refresh of this one.

with

-- Incremental run: rebuild every order that changed in ANY source since the last run: the
-- order itself, a payment or a delivery trip. A payment or a trip can arrive after its
-- order did, and the order's margin must move with it. Filter on _loaded_at, not on an
-- order date: an update (a new finished time) can arrive weeks after the order was created.
-- The watermark is fct_orders._loaded_at: the latest load across all three sources.
{% if is_incremental() %}
    -- an empty table has no max: fall back to the distant past, so every order is picked up
    watermark as (
        select coalesce(max(_loaded_at), '1900-01-01'::timestamp_ntz) as max_loaded_at
        from {{ this }}
    ),

    changed_orders as (
        select stg_orders.order_id
        from {{ ref('stg_delivery_center__orders') }} as stg_orders
        cross join watermark
        where stg_orders._loaded_at > watermark.max_loaded_at

        union distinct

        select stg_payments.order_id
        from {{ ref('stg_delivery_center__payments') }} as stg_payments
        cross join watermark
        where stg_payments._loaded_at > watermark.max_loaded_at

        union distinct

        select stg_deliveries.order_id
        from {{ ref('stg_delivery_center__deliveries') }} as stg_deliveries
        cross join watermark
        where stg_deliveries._loaded_at > watermark.max_loaded_at
    ),
{% endif %}

orders as (
    select stg_orders.*
    from {{ ref('stg_delivery_center__orders') }} as stg_orders
    {% if is_incremental() %}
        inner join changed_orders
            on stg_orders.order_id = changed_orders.order_id
    {% endif %}
),

payments as (
    select * from {{ ref('int_payments_per_order') }}
),

order_delivery as (
    select * from {{ ref('int_order_delivery') }}
),

-- left joins: 5% of orders have no payment and 2.8% no trip; they must stay [G3]
joined as (
    select
        orders.*,
        -- the order's latest load across orders, payments and trips: the watermark
        greatest(
            orders._loaded_at,
            coalesce(payments._loaded_at, orders._loaded_at),
            coalesce(order_delivery._loaded_at, orders._loaded_at)
        ) as source_loaded_at,
        payments.order_id is not null as has_payment,
        payments.paid_amount,
        payments.payment_fee,
        payments.voucher_dc_amount,
        payments.chargeback_amount,
        payments.has_missing_payment_fee,
        order_delivery.primary_driver_id,
        order_delivery.delivery_count,
        order_delivery.delivered_trip_count,
        order_delivery.driver_count,
        order_delivery.delivery_distance_meters,
        -- raw durations, minutes with decimals; negative = stages out of order [D3].
        -- From seconds: datediff('minute') counts minute boundaries crossed, so 12:00:59 ->
        -- 12:01:00 would be 1 minute and 12:00:00 -> 12:00:59 zero; 77% of orders are
        -- accepted in under a minute, where that error is the whole measure.
        datediff('second', orders.order_moment_created, orders.order_moment_accepted) / 60
            as raw_minutes_to_accept,
        datediff('second', orders.order_moment_accepted, orders.order_moment_ready) / 60
            as raw_minutes_to_ready,
        datediff('second', orders.order_moment_created, orders.order_moment_delivering) / 60
            as raw_minutes_to_dispatch,
        datediff('second', orders.order_moment_created, orders.order_moment_finished) / 60
            as raw_minutes_to_finish
    from orders
    left join payments
        on orders.order_id = payments.order_id
    left join order_delivery
        on orders.order_id = order_delivery.order_id
),

final as (
    select
        -- ids
        order_id,
        store_id,
        channel_id,
        coalesce(primary_driver_id, -1) as driver_id,  -- -1 = unknown driver [B5, R1]
        order_moment_created::date as order_date,  -- local day [C6]

        -- status
        order_status,

        -- lifecycle, local time; nulls kept, never imputed [T1, T9]
        order_moment_created,
        order_moment_accepted,
        order_moment_ready,
        order_moment_collected,
        order_moment_in_expedition,
        order_moment_delivering,
        order_moment_finished,

        -- durations, minutes; null when a stage is missing or out of order [C4, D3]
        iff(raw_minutes_to_accept >= 0, raw_minutes_to_accept, null)::number(10, 2)
            as minutes_to_accept,
        iff(raw_minutes_to_ready >= 0, raw_minutes_to_ready, null)::number(10, 2)
            as minutes_to_ready,
        iff(raw_minutes_to_dispatch >= 0, raw_minutes_to_dispatch, null)::number(10, 2)
            as minutes_to_dispatch,
        iff(raw_minutes_to_finish >= 0, raw_minutes_to_finish, null)::number(10, 2)
            as minutes_to_finish,

        -- money, BRL
        order_amount,
        order_delivery_fee,
        order_delivery_cost,  -- as in the source: null = not filled; imputed downstream [D4]
        coalesce(paid_amount, 0) as paid_amount,
        coalesce(payment_fee, 0) as payment_fee,
        coalesce(voucher_dc_amount, 0) as voucher_dc_amount,
        coalesce(chargeback_amount, 0) as chargeback_amount,

        -- deliveries
        coalesce(delivery_count, 0) as delivery_count,
        coalesce(delivered_trip_count, 0) as delivered_trip_count,
        coalesce(driver_count, 0) as driver_count,
        delivery_distance_meters,

        -- flags
        order_status = 'CANCELED' or order_moment_finished is not null as is_closed,
        coalesce(
            raw_minutes_to_accept < 0
            or raw_minutes_to_ready < 0
            or raw_minutes_to_dispatch < 0
            or raw_minutes_to_finish < 0,
            false
        ) as has_out_of_order_timestamps,
        order_status = 'CANCELED' and coalesce(delivered_trip_count, 0) > 0
            as is_canceled_but_delivered,
        not has_payment as has_no_payment,
        coalesce(has_missing_payment_fee, false) as has_missing_payment_fee,

        -- audit: the latest load across orders, payments and trips; the incremental
        -- watermark
        source_loaded_at as _loaded_at
    from joined
)

select * from final
