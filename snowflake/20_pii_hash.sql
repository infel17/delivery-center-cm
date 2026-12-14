-- =============================================================================
-- 20_pii_hash.sql: the salted hash for PII (admin.policies.hash_pii), with the salt kept
-- inside Snowflake
--
-- Run as ACCOUNTADMIN in a Snowsight worksheet (select all, Ctrl+Enter), after
-- 00_setup.sql and before the next dbt run: dbt's macro hash_pii() calls this function
-- and fails if it doesn't exist.
--
-- Why a function, not a salt in dbt: dbt writes every value it templates into the
-- compiled SQL, which ends up in target/, in manifest.json and run_results.json (uploaded
-- by deploy.yml), in the view definition and in query history. A SECURE function hides
-- its body from every role but its owner, so the salt exists only here, and dbt's SQL
-- only says admin.policies.hash_pii(driver_email).
--
-- To create or rotate the salt:
--   1. Generate a long random string:
--        python -c "import secrets; print(secrets.token_hex(32))"
--   2. Paste it into the DECLARE below, run the whole script, then UNDO the paste:
--      never save or commit this file with a real salt in it.
--   3. Run a dbt build: every hash changes with a new salt (nothing stores the old ones).
-- =============================================================================

use role accountadmin;
use schema admin.policies;

-- Builds the function body from the pasted salt. SECURE: SHOW FUNCTIONS and GET_DDL
-- return no body to any role but the owner (ACCOUNTADMIN).
declare
    salt varchar default '<paste the salt here, run, then remove it>';
    ddl varchar;
    no_salt exception (-20001, 'Paste a random salt of at least 32 characters into the DECLARE first');
begin
    if (length(salt) < 32 or startswith(salt, '<paste')) then
        raise no_salt;
    end if;
    ddl := 'create or replace secure function admin.policies.hash_pii(val varchar)
        returns varchar
        comment = ''Salted sha2-256 of lower(trim(val)) for PII; the salt lives only here''
        as $$ sha2(lower(trim(val)) || ''' || replace(salt, '''', '''''') || ''', 256) $$';
    execute immediate ddl;
    return 'admin.policies.hash_pii created';
end;

-- CREATE OR REPLACE drops the grants: give TRANSFORMER (dbt) usage back. It can call the
-- function, not read or change its body.
grant usage on database admin                            to role transformer;
grant usage on schema admin.policies                     to role transformer;
grant usage on function admin.policies.hash_pii(varchar) to role transformer;


-- -----------------------------------------------------------------------------
-- Check
-- -----------------------------------------------------------------------------
-- Same email in any case or padding -> the same 64-character hash:
select
    admin.policies.hash_pii('  Someone@Example.com ')
    = admin.policies.hash_pii('someone@example.com') as is_normalised,
    length(admin.policies.hash_pii('someone@example.com')) as hash_length;  -- 64
-- As TRANSFORMER the body must stay hidden (empty "body" column):
-- use role transformer; show user functions like 'HASH_PII' in schema admin.policies;
