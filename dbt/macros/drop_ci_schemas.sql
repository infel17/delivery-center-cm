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
