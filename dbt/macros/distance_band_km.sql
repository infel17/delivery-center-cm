{#
    1-km distance band of a delivery: 0 = under 1 km, 1 = 1 to 2 km ... 10 = 10 km or more.
    Courier pay grows with distance [D4], so the band is both how the delivery cost is
    estimated (int_delivery_cost_estimates) and how the delivery margin is cut in BI:
    one definition for both. Null distance stays null.
#}
{% macro distance_band_km(meters_column) -%}
    least(floor({{ meters_column }} / 1000), 10)
{%- endmacro %}
