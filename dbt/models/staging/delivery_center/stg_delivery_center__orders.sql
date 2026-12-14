-- One row per order: the latest version in RAW. The loader re-sends an order when a later
-- lifecycle timestamp arrives, so the latest copy is the most complete one.
-- Timestamps: UTC text -> local time (UTC-3) [T6, T8, C3].
-- Dropped: payment_order_id and delivery_order_id, always equal to order_id [G5], and the
-- order_created_* date parts, which disagree with the timestamp [T5].

with

source as (
    select * from {{ source('delivery_center', 'orders') }}
),

deduplicated as (
    -- latest version per order; also drops the loader's planted duplicates
    select *
    from source
    qualify row_number() over (partition by order_id order by _loaded_at desc) = 1
),

renamed as (
    select
        -- ids
        order_id::integer as order_id,
        store_id::integer as store_id,
        channel_id::integer as channel_id,

        -- status
        order_status,

        -- money, BRL [A7]
        order_amount::number(12, 2) as order_amount,
        order_delivery_fee::number(12, 2) as order_delivery_fee,
        -- null kept here: 0 is right only for orders with no delivery, decided downstream [M3]
        order_delivery_cost::number(12, 2) as order_delivery_cost,

        -- lifecycle, local time; null = hasn't happened (yet) [T1]
        {{ to_local_timestamp('order_moment_created') }} as order_moment_created,
        {{ to_local_timestamp('order_moment_accepted') }} as order_moment_accepted,
        {{ to_local_timestamp('order_moment_ready') }} as order_moment_ready,
        {{ to_local_timestamp('order_moment_collected') }} as order_moment_collected,
        {{ to_local_timestamp('order_moment_in_expedition') }} as order_moment_in_expedition,
        {{ to_local_timestamp('order_moment_delivering') }} as order_moment_delivering,
        {{ to_local_timestamp('order_moment_delivered') }} as order_moment_delivered,
        {{ to_local_timestamp('order_moment_finished') }} as order_moment_finished,

        -- source durations, minutes: not trusted (negative values), recomputed downstream [C5]
        order_metric_collected_time::number(12, 2) as order_metric_collected_time,
        order_metric_paused_time::number(12, 2) as order_metric_paused_time,
        order_metric_production_time::number(12, 2) as order_metric_production_time,
        order_metric_walking_time::number(12, 2) as order_metric_walking_time,
        order_metric_expediton_speed_time::number(12, 2) as order_metric_expedition_speed_time,  -- typo fixed [P4]
        order_metric_transit_time::number(12, 2) as order_metric_transit_time,
        order_metric_cycle_time::number(12, 2) as order_metric_cycle_time,

        -- audit
        _loaded_at,
        _batch_id
    from deduplicated
)

select * from renamed
