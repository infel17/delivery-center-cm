{#
    Salted sha2-256 of a PII value, lower-cased and trimmed: still joinable, not readable.

    The hashing runs in Snowflake, in the secure function admin.policies.hash_pii
    (snowflake/20_pii_hash.sql). The salt lives only in that function's body, which no role
    but its owner can see. It is never in dbt: anything dbt templates lands in the compiled
    SQL, the view definition, query history and the manifest.json / run_results.json that
    deploy.yml uploads.
#}
{% macro hash_pii(column_name) -%}
    admin.policies.hash_pii({{ column_name }})
{%- endmacro %}
