{#
    Source timestamps are text in the US 12-hour format, '1/1/2021 12:01:36 AM', in UTC [T6, T8].
    Parse them and convert to local time: all 4 cities are UTC-3, with no daylight saving
    time in 2021 [C3]. The result is timestamp_ntz in local time; null stays null.
#}
{% macro to_local_timestamp(column_name) -%}
    convert_timezone(
        'UTC',
        'America/Sao_Paulo',
        to_timestamp_ntz({{ column_name }}, 'MM/DD/YYYY HH12:MI:SS AM')
    )
{%- endmacro %}
