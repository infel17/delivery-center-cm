-- Estimated delivery cost per hub and 1-km distance band, used to fill the delivery cost
-- of delivered orders where the source left it empty [D4, M3]. Cost grows with distance
-- (corr 0.57) and the city barely matters, so the estimate is the median cost of orders
-- from the same hub in the same distance band. Too few orders (fewer than var
-- delivery_cost_min_orders, 30) -> the city's median for that band, then the overall
-- median. Medians, not means: costs are skewed.
-- One row for every hub x band (0..10, where 10 = 10 km or more).

with

orders as (
    select * from {{ ref('stg_delivery_center__orders') }}
),

order_delivery as (
    select * from {{ ref('int_order_delivery') }}
),

stores as (
    select * from {{ ref('stg_delivery_center__stores') }}
),

hubs as (
    select * from {{ ref('stg_delivery_center__hubs') }}
),

-- finished orders with a known cost and a delivered trip of a plausible distance [R2].
-- Canceled orders are left out: their cost is often a partial fare (median 6.00 against
-- 7.38), and only finished orders get an imputed cost in the headline metric [C2].
known_costs as (
    select
        stores.hub_id,
        hubs.hub_city,
        {{ distance_band_km('order_delivery.delivery_distance_meters') }} as distance_band_km,
        orders.order_delivery_cost
    from orders
    inner join order_delivery
        on orders.order_id = order_delivery.order_id
    inner join stores
        on orders.store_id = stores.store_id
    inner join hubs
        on stores.hub_id = hubs.hub_id
    where
        orders.order_status = 'FINISHED'
        and orders.order_delivery_cost is not null
        and order_delivery.delivered_trip_count > 0
        and order_delivery.delivery_distance_meters <= {{ var('max_plausible_delivery_meters') }}
),

by_hub as (
    select
        hub_id,
        distance_band_km,
        median(order_delivery_cost) as hub_median,
        count(*) as hub_n
    from known_costs
    group by hub_id, distance_band_km
),

by_city as (
    select
        hub_city,
        distance_band_km,
        median(order_delivery_cost) as city_median,
        count(*) as city_n
    from known_costs
    group by hub_city, distance_band_km
),

overall as (
    select median(order_delivery_cost) as overall_median
    from known_costs
),

bands as (
    select row_number() over (order by seq4()) - 1 as distance_band_km
    from table(generator(rowcount => 11))
),

hub_bands as (
    select
        hubs.hub_id,
        hubs.hub_city,
        bands.distance_band_km
    from hubs
    cross join bands
),

final as (
    select
        hub_bands.hub_id,
        hub_bands.distance_band_km,
        case
            when by_hub.hub_n >= {{ var('delivery_cost_min_orders') }} then by_hub.hub_median
            when by_city.city_n >= {{ var('delivery_cost_min_orders') }} then by_city.city_median
            else overall.overall_median
        end::number(12, 2) as estimated_delivery_cost,
        case
            when by_hub.hub_n >= {{ var('delivery_cost_min_orders') }} then 'hub'
            when by_city.city_n >= {{ var('delivery_cost_min_orders') }} then 'city'
            else 'overall'
        end as estimate_level,
        coalesce(by_hub.hub_n, 0) as hub_order_count,
        -- for orders with no distance: no band, so the overall median
        overall.overall_median::number(12, 2) as overall_median_delivery_cost
    from hub_bands
    cross join overall
    left join by_hub
        on
            hub_bands.hub_id = by_hub.hub_id
            and hub_bands.distance_band_km = by_hub.distance_band_km
    left join by_city
        on
            hub_bands.hub_city = by_city.hub_city
            and hub_bands.distance_band_km = by_city.distance_band_km
)

select * from final
