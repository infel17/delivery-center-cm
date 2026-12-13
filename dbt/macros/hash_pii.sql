{% macro hash_pii(column_name) -%}
    sha2(lower(trim({{ column_name }})) || '{{ env_var("DBT_PII_SALT") }}', 256)
{%- endmacro %}
