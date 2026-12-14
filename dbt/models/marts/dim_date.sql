-- One row per local day over the data window, including days with no orders, so a daily
-- trend in BI shows a gap as a zero, not a missing day.
-- The window is fixed in vars: the local data runs from 2020-12-31 (UTC 2021-01-01 00:00
-- is 21:00 the day before in Brazil) to 2021-05-07, the last finished time [T7, T8].
-- Holidays come from the seed br_holidays (national list only): no date function knows them.

with

spine as (
    {{ dbt_utils.date_spine(
        datepart='day',
        start_date="'" ~ var('date_spine_start') ~ "'::date",
        end_date="'" ~ var('date_spine_end') ~ "'::date"
    ) }}
),

holidays as (
    select * from {{ ref('br_holidays') }}
),

final as (
    select
        spine.date_day::date as date_day,
        year(spine.date_day) as year_number,
        month(spine.date_day) as month_number,
        monthname(spine.date_day) as month_name,
        date_trunc('month', spine.date_day)::date as month_start_date,
        date_trunc('week', spine.date_day)::date as week_start_date,  -- Monday (Snowflake default)
        dayofweekiso(spine.date_day) as day_of_week_number,  -- 1 = Monday ... 7 = Sunday
        dayname(spine.date_day) as day_name,
        dayofweekiso(spine.date_day) in (6, 7) as is_weekend,
        holidays.holiday_name,
        coalesce(holidays.holiday_type = 'FERIADO NACIONAL', false) as is_holiday,
        coalesce(holidays.holiday_type = 'PONTO FACULTATIVO', false) as is_optional_holiday
    from spine
    left join holidays
        on spine.date_day::date = holidays.holiday_date
)

select * from final
