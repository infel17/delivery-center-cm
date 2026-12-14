-- =============================================================================
-- 10_masking.sql: masking policies for driver personal data (PROD.PII.DIM_DRIVER_PII)
--
-- Run as ACCOUNTADMIN in a Snowsight worksheet, after 00_setup.sql, before the next
-- dbt run: dbt attaches these policies to the columns and fails if they don't exist.
-- Idempotent: every statement can be re-run safely.
--
-- Who sees what:
--   HR_ADMIN (and roles above it)  real values
--   REPORTER and everyone else     masked: name and CPF fully, phone all but the last 4 digits
--
-- The policies are created here once; dbt attaches them on every build (macro
-- apply_masking_policies, driven by meta.masking_policy on the columns in YAML), because
-- dbt recreates the table each run and a new table has no policies.
-- Already safe without a policy: the email is a salted hash, the birth date an age band.
-- =============================================================================

use role accountadmin;

-- The home for policies, created by 00_setup.sql.
use schema admin.policies;

-- is_role_in_session: true when HR_ADMIN is the primary role, a secondary role, or
-- inherited (SYSADMIN and ACCOUNTADMIN hold it). CURRENT_ROLE() would see only the
-- primary role and ignore the hierarchy.
-- To test as REPORTER in Snowsight run "use secondary roles none;" first: with the
-- default (ALL), your other roles still count, here and for grants.

-- Full mask, for values with nothing safe to show.
create masking policy if not exists mask_string_full
    as (val string) returns string ->
    case
        when is_role_in_session('HR_ADMIN') then val
        when val is null then null
        else '***MASKED***'
    end
    comment = 'PII: full mask unless HR_ADMIN is in the session';

-- Partial mask: the last 4 digits identify a number for support without exposing it.
-- Every other digit becomes *, so any phone format keeps its shape:
-- +55 37 9 7611 3483 -> +** ** * **** 3483
create masking policy if not exists mask_phone_partial
    as (val string) returns string ->
    case
        when is_role_in_session('HR_ADMIN') then val
        when val is null then null
        else regexp_replace(left(val, length(val) - 4), '[0-9]', '*') || right(val, 4)
    end
    comment = 'PII: phone, all digits but the last 4 masked unless HR_ADMIN is in the session';

-- "create ... if not exists" leaves an existing policy as it is. To change the logic of
-- one that is already attached, use "alter masking policy <name> set body -> ...":
-- "create or replace" fails while a column uses the policy.


-- -----------------------------------------------------------------------------
-- Grants: TRANSFORMER (dbt) attaches the policies but can't change or drop them
-- -----------------------------------------------------------------------------
-- Separation of duties: the policies are owned by ACCOUNTADMIN, so the role that builds
-- the tables can apply a mask but not weaken it.
grant usage on database admin          to role transformer;
grant usage on schema admin.policies   to role transformer;
grant apply on masking policy admin.policies.mask_string_full   to role transformer;
grant apply on masking policy admin.policies.mask_phone_partial to role transformer;


-- -----------------------------------------------------------------------------
-- Check
-- -----------------------------------------------------------------------------
show masking policies in schema admin.policies;
-- After the next dbt run (columns with a policy attached):
-- select * from table(prod.information_schema.policy_references(
--     ref_entity_name => 'prod.pii.dim_driver_pii', ref_entity_domain => 'table'));
