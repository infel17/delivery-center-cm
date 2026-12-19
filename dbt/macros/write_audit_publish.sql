{#
    Write-audit-publish for deploy.yml, so a model that fails a test never reaches the
    schemas Tableau reads:

      1. write    dbt builds every model into <schema>_<suffix> (PROD.MARTS_WAP, PROD.PII_WAP,
                  ...; see generate_schema_name), with var wap_schema_suffix from env
                  DBT_WAP_SUFFIX. clone_incremental_tables first copies the live incremental
                  tables there, so fct_orders merges onto the real state, not a fresh table.
      2. audit    dbt build runs every data test on those tables. Any error or failed test
                  fails the job, and step 3 never runs: the live schemas keep the last good
                  version, and the _WAP schemas keep the bad one to look at.
      3. publish  wap_publish replaces each live table with a zero-copy clone of the tested
                  one. COPY GRANTS keeps the grants of the table it replaces, and a clone keeps
                  its tags, and with them its masks, so the new table is never readable unmasked.
                  Then it re-applies the grants: each model's own grants config on its live
                  table, and var prod_schema_grants on each live schema. So a schema that was
                  dropped, and re-created here, is readable again by the same roles.

    Why clones, not ALTER SCHEMA ... SWAP WITH: a swap moves the schema-level grants with the
    schema, so REPORTER would lose PROD.MARTS. Each table is published atomically; the set of
    tables is not (a run that dies halfway publishes some): rerun the deploy.
#}


{#
    Copies the live incremental tables into the schemas this run builds in, so an
    incremental model merges onto real state.
      from_prod=false  the live table of the same target, without the WAP suffix
                       (deploy.yml: PROD.MARTS.FCT_ORDERS -> PROD.MARTS_WAP.FCT_ORDERS)
      from_prod=true   the production table (CI: PROD.MARTS.FCT_ORDERS -> DEV.CI_PR_9_MARTS...),
                       so a pull request is tested against what it will merge into
    A table that doesn't exist yet is skipped: the model then builds from scratch.
        dbt run-operation clone_incremental_tables --target prod
        dbt run-operation clone_incremental_tables --args '{from_prod: true}' --target ci
#}
{% macro clone_incremental_tables(from_prod=false) %}
    {{ assert_prod_from_deploy() }}
    {% if not from_prod and not var('wap_schema_suffix', '') %}
        {{ exceptions.raise_compiler_error(
            "clone_incremental_tables: set DBT_WAP_SUFFIX, or pass from_prod: true; "
            ~ "otherwise a table would be cloned onto itself"
        ) }}
    {% endif %}

    {% for node in graph.nodes.values()
        if node.resource_type == 'model' and node.config.materialized == 'incremental' %}
        {% if from_prod %}
            {% set source = adapter.get_relation(var('prod_database'), node.config.schema, node.alias) %}
        {% else %}
            {% set source = adapter.get_relation(node.database, _wap_live_schema(node.schema), node.alias) %}
        {% endif %}
        {% set target_name = node.database ~ '.' ~ node.schema ~ '.' ~ node.alias %}

        {% if source is none %}
            {{ log("No live " ~ node.alias ~ " to clone: it builds from scratch", info=true) }}
        {% elif source.render() | lower == target_name | lower %}
            {{ exceptions.raise_compiler_error(
                "clone_incremental_tables: " ~ target_name ~ " would be cloned onto itself"
            ) }}
        {% else %}
            {% do run_query("create schema if not exists " ~ node.database ~ "." ~ node.schema) %}
            {% do run_query("create or replace " ~ _table_kind(node) ~ " " ~ target_name ~ " clone " ~ source) %}
            {{ log("Cloned " ~ source ~ " -> " ~ target_name, info=true) }}
        {% endif %}
    {% endfor %}
{% endmacro %}


{#
    Publishes every table model from its _<suffix> schema into the live schema. Runs only
    after a green dbt build with the same DBT_WAP_SUFFIX.
        dbt run-operation wap_publish --target prod
#}
{% macro wap_publish() %}
    {{ assert_prod_from_deploy() }}
    {% if not var('wap_schema_suffix', '') %}
        {{ exceptions.raise_compiler_error("wap_publish: DBT_WAP_SUFFIX is not set: nothing to publish from") }}
    {% endif %}

    {% set live_schemas = [] %}
    {% for node in graph.nodes.values()
        if node.resource_type == 'model' and node.config.materialized in ['table', 'incremental'] %}
        {% set built = adapter.get_relation(node.database, node.schema, node.alias) %}
        {% if built is none %}
            {{ exceptions.raise_compiler_error(
                "wap_publish: " ~ node.database ~ "." ~ node.schema ~ "." ~ node.alias
                ~ " was not built: run dbt build first"
            ) }}
        {% endif %}
        {% set live_schema = node.database ~ '.' ~ _wap_live_schema(node.schema) %}
        {% set live = live_schema ~ '.' ~ node.alias %}
        {% do run_query("create schema if not exists " ~ live_schema) %}
        {% do run_query("create or replace " ~ _table_kind(node) ~ " " ~ live ~ " clone " ~ built ~ " copy grants") %}
        {% for statement in _wap_table_grants(node, live) %}
            {% do run_query(statement) %}
        {% endfor %}
        {{ log("Published " ~ built ~ " -> " ~ live, info=true) }}
        {% if live_schema not in live_schemas %}
            {% do live_schemas.append(live_schema) %}
        {% endif %}
    {% endfor %}

    {# After the tables, so USAGE never opens a schema before its tables (and masks) are in. #}
    {% for live_schema in live_schemas %}
        {% for statement in _wap_schema_grants(live_schema) %}
            {% do run_query(statement) %}
        {% endfor %}
        {{ log("Grants re-applied on " ~ live_schema, info=true) }}
    {% endfor %}
{% endmacro %}


{#
    The grants of a model's own config (e.g. dim_driver_pii: select to reporter), on its live
    table. COPY GRANTS already keeps them when a table is replaced; this covers a table
    published for the first time, e.g. into a schema that was dropped.
#}
{% macro _wap_table_grants(node, live) %}
    {% set statements = [] %}
    {% for privilege, roles in (node.config.get('grants') or {}).items() %}
        {% for role in roles %}
            {% do statements.append("grant " ~ privilege ~ " on table " ~ live ~ " to role " ~ role) %}
        {% endfor %}
    {% endfor %}
    {{ return(statements) }}
{% endmacro %}


{# The grants var prod_schema_grants lists for a live schema (database.schema). #}
{% macro _wap_schema_grants(live_schema) %}
    {% set schema_name = live_schema.split('.')[-1] | lower %}
    {% set grants = var('prod_schema_grants', {}).get(schema_name, {}) %}
    {% set statements = [] %}
    {% for role in grants.get('usage', []) %}
        {% do statements.append("grant usage on schema " ~ live_schema ~ " to role " ~ role) %}
    {% endfor %}
    {% for role in grants.get('select_all_tables', []) %}
        {% do statements.append("grant select on all tables in schema " ~ live_schema ~ " to role " ~ role) %}
    {% endfor %}
    {{ return(statements) }}
{% endmacro %}


{#
    Prints the grant statements wap_publish would run, without running anything:
        dbt run-operation wap_grants_preview --target dev --vars '{wap_schema_suffix: wap}'
#}
{% macro wap_grants_preview() %}
    {% set live_schemas = [] %}
    {% for node in graph.nodes.values()
        if node.resource_type == 'model' and node.config.materialized in ['table', 'incremental'] %}
        {% set live_schema = node.database ~ '.' ~ _wap_live_schema(node.schema) %}
        {% for statement in _wap_table_grants(node, live_schema ~ '.' ~ node.alias) %}
            {{ log(statement, info=true) }}
        {% endfor %}
        {% if live_schema not in live_schemas %}
            {% do live_schemas.append(live_schema) %}
        {% endif %}
    {% endfor %}
    {% for live_schema in live_schemas %}
        {% for statement in _wap_schema_grants(live_schema) %}
            {{ log(statement, info=true) }}
        {% endfor %}
    {% endfor %}
{% endmacro %}


{# MARTS_WAP -> MARTS: the live schema a WAP schema publishes into. #}
{% macro _wap_live_schema(schema) %}
    {%- set suffix = '_' ~ var('wap_schema_suffix') -%}
    {%- if not (schema | lower).endswith(suffix | lower) -%}
        {{ exceptions.raise_compiler_error("_wap_live_schema: " ~ schema ~ " has no " ~ suffix ~ " suffix") }}
    {%- endif -%}
    {{ return(schema[:(schema | length) - (suffix | length)]) }}
{%- endmacro %}


{#
    "transient table" or "table", as dbt built the model (dbt-snowflake: transient by
    default). Snowflake can't clone a transient table into a permanent one.
#}
{% macro _table_kind(node) %}
    {{- return('transient table' if node.config.get('transient', true) else 'table') -}}
{%- endmacro %}
