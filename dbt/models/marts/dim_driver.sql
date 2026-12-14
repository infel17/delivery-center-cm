-- One row per driver, plus the unknown driver -1 for orders with no delivered trip or a
-- trip with no driver [B5, R1]. No personal data: that is in dim_driver_pii.
-- Derived attributes:
--   driver_city: the hub city of most of the driver's delivered trips. 4,577 of 4,583
--     drivers who delivered worked in one city; the 6 exceptions are ignored [E5].
--     Drivers who never delivered (241) get no city [R3].
--   is_shared_account: more than shared_account_daily_trips delivered trips in one day.
--     No person does that; it is a logistic operator's generic login [E6].

with

drivers as (
    select * from {{ ref('stg_delivery_center__drivers') }}
),

deliveries as (
    select * from {{ ref('stg_delivery_center__deliveries') }}
),

orders as (
    select * from {{ ref('stg_delivery_center__orders') }}
),

stores as (
    select * from {{ ref('dim_store') }}
),

driver_days as (
    select * from {{ ref('int_driver_daily_deliveries') }}
),

-- delivered trips per driver and city; the city with the most trips wins
-- (ties: alphabetical, so the result is deterministic)
driver_city as (
    select
        deliveries.driver_id,
        stores.hub_city as driver_city
    from deliveries
    inner join orders
        on deliveries.order_id = orders.order_id
    inner join stores
        on orders.store_id = stores.store_id
    where
        deliveries.delivery_status = 'DELIVERED'
        and deliveries.driver_id is not null
    group by deliveries.driver_id, stores.hub_city
    qualify row_number() over (
        partition by deliveries.driver_id
        order by count(*) desc, stores.hub_city
    ) = 1
),

busiest_day as (
    select
        driver_id,
        max(delivered_trip_count) as max_daily_delivered_trips
    from driver_days
    group by driver_id
),

known_drivers as (
    select
        drivers.driver_id,
        drivers.driver_modal,
        drivers.driver_type,
        driver_city.driver_city,
        coalesce(
            busiest_day.max_daily_delivered_trips > {{ var('shared_account_daily_trips') }},
            false
        ) as is_shared_account,
        false as is_unknown_driver
    from drivers
    left join driver_city
        on drivers.driver_id = driver_city.driver_id
    left join busiest_day
        on drivers.driver_id = busiest_day.driver_id
),

-- the unknown member, so every fct_orders.driver_id has a row here and an inner join
-- in BI loses no orders
unknown_driver as (
    select
        -1 as driver_id,
        'UNKNOWN' as driver_modal,
        'UNKNOWN' as driver_type,
        null as driver_city,
        false as is_shared_account,
        true as is_unknown_driver
),

final as (
    select * from known_drivers
    union all
    select * from unknown_driver
)

select * from final
