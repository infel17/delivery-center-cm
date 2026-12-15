{#
    Post-hook: tag the PII columns of the model just built with var pii_tag
    (admin.policies.pii). The tag carries its masking policy (snowflake/10_masking.sql), so a
    tagged column is masked for everyone but HR_ADMIN: dbt never attaches a policy itself.

    Which column is PII, and what kind, is declared in the model's YAML, next to the column:
        config:
          meta: {pii: phone}        # name, phone or cpf: the tag's allowed values
    The tag is owned by ACCOUNTADMIN; TRANSFORMER may only apply it.

    Why a post-hook: a table materialization recreates the table on every run, and a new
    table has no tags. dbt runs post-hooks before it applies the model's grants, so the
    masks are on before anyone but the owner can read the new table.
#}

{% macro apply_pii_tags() %}
    {%- set assignments = [] -%}
    {%- for column in model.columns.values() -%}
        {%- set column_meta = column.get('config', {}).get('meta', {}) or column.get('meta', {}) -%}
        {%- if column_meta.get('pii') -%}
            {%- do assignments.append(
                'column ' ~ adapter.quote(column.name | upper)
                ~ ' set tag ' ~ var('pii_tag') ~ " = '" ~ column_meta['pii'] ~ "'"
            ) -%}
        {%- endif -%}
    {%- endfor -%}

    {#- At parse time dbt renders hooks before the YAML columns are attached: nothing to check yet. -#}
    {%- if not execute -%}
        {{ return('') }}
    {%- endif -%}

    {%- if assignments | length == 0 -%}
        {{ exceptions.raise_compiler_error(
            "apply_pii_tags: " ~ model.name ~ " has no column with meta.pii"
        ) }}
    {%- endif %}

    alter table {{ this }} modify
        {{ assignments | join(',\n        ') }}
{% endmacro %}
