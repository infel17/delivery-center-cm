{#
    Drops every schema a CI run built: <target.schema> and <target.schema>_<custom schema>,
    e.g. ci_pr_9 and ci_pr_9_staging. Called by .github/workflows/ci.yml at the end of a run.

    Refuses to run on any target but ci, so it can never drop a dev or prod schema.
        dbt run-operation drop_ci_schemas --target ci
#}
{% macro drop_ci_schemas() %}
    {% if target.name != 'ci' or not target.schema.lower().startswith('ci_pr_') %}
        {{ exceptions.raise_compiler_error(
            "drop_ci_schemas runs only on the ci target with a ci_pr_* schema, not "
            ~ target.name ~ " / " ~ target.schema
        ) }}
    {% endif %}

    {% set prefix = target.schema | upper %}
    {% set schemas = run_query(
        "select schema_name from " ~ target.database ~ ".information_schema.schemata"
        ~ " where schema_name = '" ~ prefix ~ "'"
        ~ " or startswith(schema_name, '" ~ prefix ~ "_')"
    ).columns[0].values() %}

    {% for schema in schemas %}
        {% do run_query("drop schema if exists " ~ target.database ~ "." ~ schema ~ " cascade") %}
        {{ log("Dropped " ~ target.database ~ "." ~ schema, info=true) }}
    {% endfor %}
    {% if schemas | length == 0 %}
        {{ log("No CI schemas to drop for " ~ prefix, info=true) }}
    {% endif %}
{% endmacro %}


{#
    Drops every CI_* schema in the target database older than max_age_hours: CI runs
    killed before their cleanup step, and local throwaway runs (DBT_SCHEMA=ci_local_<x>).
    Called nightly by .github/workflows/cleanup.yml. Only CI_* schemas, only on the ci
    target, only in DEV: a dev or prod schema can never match.
        dbt run-operation drop_stale_ci_schemas --args '{max_age_hours: 24}' --target ci
#}
{% macro drop_stale_ci_schemas(max_age_hours=24) %}
    {% if target.name != 'ci' or target.database | lower != 'dev' %}
        {{ exceptions.raise_compiler_error(
            "drop_stale_ci_schemas runs only on the ci target in DEV, not "
            ~ target.name ~ " / " ~ target.database
        ) }}
    {% endif %}

    {% set schemas = run_query(
        "select schema_name from " ~ target.database ~ ".information_schema.schemata"
        ~ " where startswith(schema_name, 'CI_')"
        ~ " and created < dateadd('hour', -" ~ (max_age_hours | int) ~ ", current_timestamp())"
    ).columns[0].values() %}

    {% for schema in schemas %}
        {% do run_query("drop schema if exists " ~ target.database ~ "." ~ schema ~ " cascade") %}
        {{ log("Dropped stale " ~ target.database ~ "." ~ schema, info=true) }}
    {% endfor %}
    {% if schemas | length == 0 %}
        {{ log("No stale CI schemas older than " ~ max_age_hours ~ " h", info=true) }}
    {% endif %}
{% endmacro %}
