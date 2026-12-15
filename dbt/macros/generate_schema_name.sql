{#
    Where a model, seed or test lands:
      prod        the custom schema as is: MARTS, PII, STAGING...
      dev, ci     <target.schema>_<custom schema>: dbt_jane_marts, ci_pr_9_marts...

    Write-audit-publish (deploy.yml): with var wap_schema_suffix set (env DBT_WAP_SUFFIX),
    every model and seed is built into <schema>_<suffix> instead (PROD.MARTS_WAP...), tested
    there, and only then published into the live schema (macro wap_publish). Tests and their
    stored failures keep the normal name: they are not published.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {%- set schema = target.schema -%}
    {%- elif target.name == 'prod' -%}
        {%- set schema = custom_schema_name | trim -%}
    {%- else -%}
        {%- set schema = target.schema ~ '_' ~ (custom_schema_name | trim) -%}
    {%- endif -%}

    {%- set suffix = var('wap_schema_suffix', '') -%}
    {%- if suffix and node is not none and node.resource_type in ['model', 'seed', 'snapshot'] -%}
        {%- set schema = schema ~ '_' ~ suffix -%}
    {%- endif -%}

    {{ schema }}
{%- endmacro %}
