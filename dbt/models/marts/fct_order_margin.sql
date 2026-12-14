-- One row per order: the margin Delivery Center makes or loses on it [K1, K2].
--   margin_before_commission = delivery fee - delivery cost - payment fee - voucher_dc
-- The commission (take rate x order_amount) is not in the data: Tableau applies it as a
-- parameter on top [A4]. Break-even take rate = -sum(margin_before_commission) /
-- sum(order_amount), always as a ratio of sums.
-- Built on fct_orders, as a table rebuilt every run: the delivery cost estimates and the
-- metric definition here can change, and a rebuild keeps every row on the current version.
-- Every order stays in the table; is_in_headline_metric says which ones the main number
-- counts [D6].

with

orders as (
    select * from {{ ref('fct_orders') }}
),

stores as (
    select * from {{ ref('stg_delivery_center__stores') }}
),

cost_estimates as (
    select * from {{ ref('int_delivery_cost_estimates') }}
),

overall_cost_estimate as (
    select max(overall_median_delivery_cost) as overall_median_delivery_cost
    from cost_estimates
),

-- the estimate for the order's hub and distance band; no distance -> the overall median
estimated as (
    select
        orders.*,
        coalesce(
            cost_estimates.estimated_delivery_cost,
            overall_cost_estimate.overall_median_delivery_cost
        ) as estimated_delivery_cost
    from orders
    left join stores
        on orders.store_id = stores.store_id
    left join cost_estimates
        on
            stores.hub_id = cost_estimates.hub_id
            and {{ distance_band_km('orders.delivery_distance_meters') }}
            = cost_estimates.distance_band_km
    cross join overall_cost_estimate
),

-- delivery cost: no delivered trip -> 0 (nothing to pay); delivered but empty -> estimate
costed as (
    select
        *,
        case
            when order_delivery_cost is not null then order_delivery_cost
            when delivered_trip_count > 0 then estimated_delivery_cost
            else 0
        end as delivery_cost,
        -- implausible distances [R2] -> null, so BI can neither sum them per km nor band them
        iff(
            delivery_distance_meters <= {{ var('max_plausible_delivery_meters') }},
            delivery_distance_meters,
            null
        ) as plausible_distance_meters
    from estimated
),

final as (
    select
        -- ids and the keys the margin is cut by, so it can be read without a join
        order_id,
        store_id,
        channel_id,
        driver_id,
        order_date,
        order_status,

        -- money, BRL
        order_amount,
        order_delivery_fee,
        delivery_cost,
        payment_fee,
        voucher_dc_amount,
        order_delivery_fee
        - delivery_cost
        - payment_fee
        - voucher_dc_amount as margin_before_commission,

        -- delivery economics, for the monetization diagnostics: what the delivery itself
        -- earns, by distance, and whether the customer got it free [P1, P3]
        order_delivery_fee - delivery_cost as delivery_margin,
        cast(plausible_distance_meters / 1000 as number(10, 3)) as delivery_distance_km,
        cast({{ distance_band_km('plausible_distance_meters') }} as number(38, 0))
            as distance_band_km,

        -- flags
        order_delivery_cost is null and delivered_trip_count > 0 as is_delivery_cost_imputed,
        order_amount > {{ var('order_amount_outlier_threshold') }} as is_amount_outlier,
        -- delivered, but the customer paid no delivery fee
        delivered_trip_count > 0 and order_delivery_fee = 0 as is_free_delivery,
        -- the orders the main number counts: finished, closed, not an amount outlier [D6]
        order_status = 'FINISHED'
        and order_moment_finished is not null
        and order_amount <= {{ var('order_amount_outlier_threshold') }} as is_in_headline_metric
    from costed
)

select * from final
