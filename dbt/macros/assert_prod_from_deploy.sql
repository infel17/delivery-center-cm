{#
    PROD is written only by deploy.yml: write-audit-publish, the code of main, one deploy at
    a time. A run with --target prod from a laptop would skip all three and write straight
    into the schemas Tableau reads.

    Allowed only when both hold:
      GITHUB_ACTIONS = true     set by GitHub on every Actions runner, never on a laptop
      DBT_WAP_SUFFIX is set     only deploy.yml sets it: dbt builds into *_WAP, not live
    Every other target (dev, ci) passes untouched.

    Called from on-run-start and from the macros that write to PROD through run-operation,
    where on-run-start doesn't fire (clone_incremental_tables, wap_publish). Only the
    commands that write are blocked (flags.WHICH, the command's name): read-only ones
    (compile, show, docs generate, source freshness, ls) still work against prod. They need
    the check skipped explicitly: docs generate and compile render the on-run-start hook too.

    This guards against a mistake, not an attacker: anyone holding TRANSFORMER can still
    write to PROD by hand. Removing that is a grants change in Snowflake (only SVC_DBT
    would hold write access to PROD).
#}
{% macro assert_prod_from_deploy() %}
    {% set writes = flags.WHICH in ['build', 'run', 'test', 'seed', 'snapshot', 'run-operation', 'clone', 'retry'] %}
    {% if execute and target.name == 'prod' and writes %}
        {% if env_var('GITHUB_ACTIONS', '') != 'true' or not var('wap_schema_suffix', '') %}
            {{ exceptions.raise_compiler_error(
                "Target prod is written only by the Deploy workflow (.github/workflows/deploy.yml). "
                ~ "Use --target dev locally; to deploy, merge into main or run "
                ~ "'gh workflow run deploy.yml'."
            ) }}
        {% endif %}
    {% endif %}
    {{ return('') }}
{% endmacro %}
