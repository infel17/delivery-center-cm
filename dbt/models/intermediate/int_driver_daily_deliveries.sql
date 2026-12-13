-- One row per driver per local day: how many delivered trips the driver made.
-- Deliveries have no timestamp of their own, so a trip takes the local day its order
-- was created [C6]. Feeds the shared-account rule: no person makes > 50 deliveries a
-- day, so such an id is a logistic operator's shared account [E6].

with

deliveries as (
    select * from {{ ref('stg_delivery_center__deliveries') }}
),

orders as (
    select * from {{ ref('stg_delivery_center__orders') }}
),

per_driver_day as (
    select
        deliveries.driver_id,
        orders.order_moment_created::date as delivery_date,
        count(*) as delivered_trip_count,
        count(distinct deliveries.order_id) as order_count
    from deliveries
    inner join orders
        on deliveries.order_id = orders.order_id
    where
        deliveries.delivery_status = 'DELIVERED'
        and deliveries.driver_id is not null
    group by deliveries.driver_id, orders.order_moment_created::date
)

select * from per_driver_day
