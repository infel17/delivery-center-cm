-- One row per sales channel. The take rate is set per channel_type [A4].
-- One channel has no orders; it stays, a dimension lists every member [S6].

with

channels as (
    select * from {{ ref('stg_delivery_center__channels') }}
),

final as (
    select
        channel_id,
        channel_name,
        channel_type
    from channels
)

select * from final
