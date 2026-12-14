-- Fails when more than max_percent of the rows have the boolean column true.
-- For data-quality flags on known source issues: a flagged row is not an error (the
-- models handle it), but a batch where the share jumps means the source got worse.
-- Use it with severity: warn, so it reports without stopping the build.
-- Returns one row, the actual share, only when it is above the limit.

{% test true_share_at_most(model, column_name, max_percent) %}

with share as (
    select 100 * avg(iff({{ column_name }}, 1, 0)) as true_percent
    from {{ model }}
)

select true_percent
from share
where true_percent > {{ max_percent }}

{% endtest %}
