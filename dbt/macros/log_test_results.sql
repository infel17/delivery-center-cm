{#
    on-run-end hook: appends one row per data test of this run to <audit schema>.dbt_test_results,
    so data quality has a history: when did is_delivery_cost_imputed start warning, how did
    has_no_payment's share move batch after batch. The failing rows themselves are in the
    store_failures tables (schema test_failures, prod only), which hold the latest run only.

    The audit schema is AUDIT in prod and <target.schema>_audit elsewhere (CI's is dropped with
    the rest of ci_pr_<n>_*). Unit tests are skipped: they test code, not data.
#}
{% macro log_test_results(results) %}
    {%- if not execute -%}
        {{ return('') }}
    {%- endif -%}

    {%- set tests = [] -%}
    {%- for result in results if result.node.resource_type == 'test' -%}
        {%- do tests.append(result) -%}
    {%- endfor -%}
    {%- if tests | length == 0 -%}
        {{ return('') }}
    {%- endif -%}

    {%- set schema = 'audit' if target.name == 'prod' else target.schema ~ '_audit' -%}
    {%- set log_table = target.database ~ '.' ~ schema ~ '.dbt_test_results' -%}

    {%- do run_query("create schema if not exists " ~ target.database ~ "." ~ schema) -%}
    {%- do run_query(
        "create table if not exists " ~ log_table ~ " (
            invocation_id varchar,
            run_started_at timestamp_tz,
            target_name varchar,
            git_sha varchar,
            test_name varchar,
            tested_node varchar,
            status varchar,
            failures number(38, 0),
            execution_seconds number(12, 3),
            message varchar
        ) comment = 'One row per data test per dbt run (macro log_test_results)'"
    ) -%}

    {%- set rows = [] -%}
    {%- for result in tests -%}
        {%- do rows.append(
            "(" ~ _sql_string(invocation_id)
            ~ ", " ~ _sql_string(run_started_at.isoformat()) ~ "::timestamp_tz"
            ~ ", " ~ _sql_string(target.name)
            ~ ", " ~ _sql_string(env_var('GITHUB_SHA', 'local'))
            ~ ", " ~ _sql_string(result.node.name)
            ~ ", " ~ _sql_string(result.node.attached_node)
            ~ ", " ~ _sql_string(result.status)
            ~ ", " ~ (result.failures if result.failures is not none else 'null')
            ~ ", " ~ (result.execution_time | round(3))
            ~ ", " ~ _sql_string(result.message)
            ~ ")"
        ) -%}
    {%- endfor -%}

    {%- do run_query("insert into " ~ log_table ~ " values " ~ rows | join(",\n")) -%}
    {{- log("Logged " ~ tests | length ~ " test results to " ~ log_table, info=true) -}}
    {{ return('') }}
{% endmacro %}


{# A Snowflake string literal, or null. #}
{% macro _sql_string(value) -%}
    {%- if value is none -%}
        null
    {%- else -%}
        '{{ value | string | replace("\\", "\\\\") | replace("'", "''") }}'
    {%- endif -%}
{%- endmacro %}
