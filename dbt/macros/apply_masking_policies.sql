{#
    Post-hook: attach Snowflake masking policies to the columns of the model just built.

    Which policy goes on which column is declared in the model's YAML, next to the column:
        config:
          meta: {pii: true, masking_policy: mask_string_full}
    The policies themselves live in var masking_policy_schema (created by
    snowflake/10_masking.sql, owned by ACCOUNTADMIN; TRANSFORMER may only apply them).

    Why a post-hook: a table materialization recreates the table on every run, and a new
    table has no policies. dbt runs post-hooks before it applies the model's grants, so
    the masks are on before anyone but the owner can read the new table.
#}

{% macro apply_masking_policies() %}
    {%- set assignments = [] -%}
    {%- for column in model.columns.values() -%}
        {%- set column_meta = column.get('config', {}).get('meta', {}) or column.get('meta', {}) -%}
        {%- if column_meta.get('masking_policy') -%}
            {%- do assignments.append(
                'column ' ~ adapter.quote(column.name | upper)
                ~ ' set masking policy ' ~ var('masking_policy_schema') ~ '.' ~ column_meta['masking_policy']
                ~ ' force'
            ) -%}
        {%- endif -%}
    {%- endfor -%}

    {#- At parse time dbt renders hooks before the YAML columns are attached: nothing to check yet. -#}
    {%- if not execute -%}
        {{ return('') }}
    {%- endif -%}

    {%- if assignments | length == 0 -%}
        {{ exceptions.raise_compiler_error(
            "apply_masking_policies: " ~ model.name ~ " has no column with meta.masking_policy"
        ) }}
    {%- endif %}

    alter table {{ this }} modify
        {{ assignments | join(',\n        ') }}
{% endmacro %}
