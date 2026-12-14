-- dim_driver must hold exactly one unknown driver (-1), and is_unknown_driver must be
-- true for it and false for every other row. fct_orders points orders with no delivered
-- trip at -1, so without this row they would drop out of an inner join in BI [B5, R1].
-- Returns a row only on a mismatch.

with checks as (
    select
        count_if(driver_id = -1) as unknown_driver_rows,
        count_if(is_unknown_driver != (driver_id = -1)) as mismatched_flag_rows
    from {{ ref('dim_driver') }}
)

select *
from checks
where
    unknown_driver_rows != 1
    or mismatched_flag_rows > 0
