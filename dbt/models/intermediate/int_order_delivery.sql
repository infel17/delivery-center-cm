-- One row per order that has at least one delivery trip. An order can have several trips
-- (up to 8), with several drivers [G2, B3]. This model picks one driver and one distance
-- per order, so the fact table can join it 1:1.

with

deliveries as (
    select * from {{ ref('stg_delivery_center__deliveries') }}
),

-- The order's driver: the driver of the last DELIVERED trip that has a driver [B4].
-- delivery_id grows with time, so the largest id is the last trip.
primary_driver as (
    select
        order_id,
        driver_id as primary_driver_id
    from deliveries
    where
        delivery_status = 'DELIVERED'
        and driver_id is not null
    qualify row_number() over (partition by order_id order by delivery_id desc) = 1
),

per_order as (
    select
        order_id,

        -- counts
        count(*) as delivery_count,
        count_if(delivery_status = 'DELIVERED') as delivered_trip_count,
        -- every driver of a delivered trip was paid, so they all count [B3]
        count(distinct iff(delivery_status = 'DELIVERED', driver_id, null)) as driver_count,

        -- all trips of an order share one distance: take it once, never sum it [B3]
        max(delivery_distance_meters) as delivery_distance_meters,

        -- audit: the latest load of any of the order's trips; fct_orders' watermark
        max(_loaded_at) as _loaded_at
    from deliveries
    group by order_id
),

final as (
    select
        per_order.order_id,
        -- no delivered trip with a known driver -> the unknown driver -1 [B5, R1]
        coalesce(primary_driver.primary_driver_id, -1) as primary_driver_id,
        per_order.delivery_count,
        per_order.delivered_trip_count,
        per_order.driver_count,
        per_order.delivery_distance_meters,
        per_order._loaded_at
    from per_order
    left join primary_driver
        on per_order.order_id = primary_driver.order_id
)

select * from final
