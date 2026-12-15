-- =============================================================================
-- 00_setup.sql: one-time Snowflake account setup for the Delivery Center project
--
-- Run as ACCOUNTADMIN in a Snowsight worksheet (select all, Ctrl+Enter).
-- Idempotent: every statement can be re-run safely ("if not exists", and grants
-- are no-ops when they already exist).
--
-- Creates:
--   * a security database for policies (ADMIN)
--   * one X-Small warehouse with a cost guard (WH_XS + resource monitor)
--   * the databases RAW_SOURCE, RAW, DEV and PROD
--   * the schema PROD.MARTS, the only one BI reads
--   * the schema PROD.PII (driver personal data): masked for REPORTER, real for HR_ADMIN
--   * the roles LOADER, TRANSFORMER, REPORTER and HR_ADMIN, with least-privilege grants
--   * two service users (SVC_LOADER, SVC_DBT) for key-pair authentication
-- PII tags and their masking policies come later, in 10_masking.sql.
-- =============================================================================

use role accountadmin;

-- The person running this script. Quoted, because Snowflake user names can be
-- lowercase, and an unquoted name would be upper-cased.
set my_user = '"' || current_user() || '"';


-- -----------------------------------------------------------------------------
-- 1. Security objects: authentication policy for personal access tokens (PATs)
-- -----------------------------------------------------------------------------
-- Policies are schema-level objects, so they need a home.
create database if not exists admin
    comment = 'Security and governance objects (policies, tags)';
create schema if not exists admin.policies;

-- By default a person's PAT only works under a network policy (IP allow-list).
-- A home IP changes, so we allow PATs without one. Automation uses key-pair auth.
create authentication policy if not exists admin.policies.pat_without_network_policy
    pat_policy = (network_policy_evaluation = ENFORCED_NOT_REQUIRED)
    comment = 'Personal PATs for local dev; the user IP is dynamic. Service users use key-pair auth.';

-- A user can hold only one authentication policy, and SET fails if one is
-- already attached. Unset first (a no-op when none is attached), then set:
-- that keeps the script re-runnable.
alter user identifier($my_user) unset authentication policy;
alter user identifier($my_user)
    set authentication policy admin.policies.pat_without_network_policy;


-- -----------------------------------------------------------------------------
-- 2. Compute: one small warehouse, plus a cost guard
-- -----------------------------------------------------------------------------
-- STANDARD on purpose: new accounts default to ADAPTIVE warehouses, which pick
-- their own size and suspend timing. We want a fixed, explainable setup.
-- If WH_XS already exists as ADAPTIVE, run "drop warehouse wh_xs;" once, then
-- re-run this script (a warehouse holds no data).
create warehouse if not exists wh_xs
    warehouse_type = 'STANDARD'
    warehouse_size = xsmall
    auto_suspend = 60           -- seconds idle before it stops billing
    auto_resume = true          -- starts again by itself on the next query
    initially_suspended = true  -- don't start billing at creation
    comment = 'Single warehouse for loading, dbt and BI (small project)';

-- Stop the warehouse if it burns more credits than expected.
create resource monitor if not exists rm_project_monthly
    with credit_quota = 20
    frequency = monthly
    start_timestamp = immediately
    triggers
        on 75 percent do notify
        on 100 percent do suspend;

alter warehouse wh_xs set resource_monitor = rm_project_monthly;


-- -----------------------------------------------------------------------------
-- 3. Storage: one database per layer or environment
-- -----------------------------------------------------------------------------
-- RAW_SOURCE simulates the source system: a frozen copy of the Kaggle CSVs.
-- RAW is the warehouse landing zone, filled batch by batch by the loader.
-- DEV and PROD hold dbt output. dbt creates the schemas inside them itself.
create database if not exists raw_source comment = 'Simulated source system: frozen Kaggle snapshot';
create database if not exists raw        comment = 'Landing zone: append-only batches from the loader';
create database if not exists dev        comment = 'dbt development and CI schemas';
create database if not exists prod       comment = 'dbt production marts, read by BI';

create schema if not exists raw_source.delivery_center;
create schema if not exists raw.delivery_center;

-- Time Travel: RAW is the only layer that can't be rebuilt (in a real pipeline the source
-- moves on), so it keeps 7 days of history instead of the default 1: a bad load or an
-- accidental DELETE can be undone for a week. dbt's tables in DEV and PROD are transient
-- (at most 1 day, no Fail-safe): they are rebuilt from RAW. See docs/runbooks/time_travel.md.
alter database raw set data_retention_time_in_days = 7;


-- -----------------------------------------------------------------------------
-- 4. Roles (functional, least privilege)
-- -----------------------------------------------------------------------------
create role if not exists loader      comment = 'Loads CSVs into RAW_SOURCE and batches into RAW';
create role if not exists transformer comment = 'Runs dbt: reads RAW, builds DEV and PROD';
create role if not exists reporter    comment = 'BI read access to PROD marts; PII masked';
create role if not exists hr_admin    comment = 'Reporter plus unmasked driver PII';

-- Role hierarchy: HR_ADMIN can do everything REPORTER can.
grant role reporter to role hr_admin;

-- Best practice: custom roles roll up to SYSADMIN, so admins can manage
-- the objects these roles create.
grant role loader      to role sysadmin;
grant role transformer to role sysadmin;
grant role hr_admin    to role sysadmin;

-- Every role needs the warehouse.
grant usage on warehouse wh_xs to role loader;
grant usage on warehouse wh_xs to role transformer;
grant usage on warehouse wh_xs to role reporter;

-- LOADER: owns the two landing schemas (creates tables, stages and file formats).
grant usage on database raw_source to role loader;
grant usage on database raw        to role loader;
grant ownership on schema raw_source.delivery_center to role loader copy current grants;
grant ownership on schema raw.delivery_center        to role loader copy current grants;

-- TRANSFORMER: reads RAW only (never RAW_SOURCE), and builds in DEV and PROD.
grant usage  on database raw                                   to role transformer;
grant usage  on schema raw.delivery_center                     to role transformer;
grant select on all tables    in schema raw.delivery_center    to role transformer;
grant select on future tables in schema raw.delivery_center    to role transformer;
grant usage, create schema on database dev  to role transformer;
grant usage, create schema on database prod to role transformer;

-- PROD.MARTS: created here, not by dbt, so REPORTER can be granted on it before the first
-- dbt run. TRANSFORMER owns it, so dbt builds in it as it does in the schemas it creates.
create schema if not exists prod.marts comment = 'dbt marts: the only schema BI reads';
grant ownership on schema prod.marts to role transformer copy current grants;

-- Migration: earlier versions of this script granted REPORTER all of PROD. Revoke that
-- first (no-ops on a fresh account); the grants below then give back only PROD.MARTS.
-- Future grants must be revoked at the level they were made.
revoke usage  on future schemas in database prod from role reporter;
revoke select on future tables  in database prod from role reporter;
revoke select on future views   in database prod from role reporter;
revoke usage  on all schemas    in database prod from role reporter;
revoke select on all tables     in database prod from role reporter;
revoke select on all views      in database prod from role reporter;

-- REPORTER: reads PROD.MARTS only, including tables and views dbt creates there later.
-- STAGING and INTERMEDIATE are build steps, not products: BI never reads them.
grant usage  on database prod                         to role reporter;
grant usage  on schema prod.marts                     to role reporter;
grant select on all tables    in schema prod.marts    to role reporter;
grant select on future tables in schema prod.marts    to role reporter;
grant select on all views     in schema prod.marts    to role reporter;
grant select on future views  in schema prod.marts    to role reporter;

-- PROD.PII: dim_driver_pii. Its own schema because REPORTER's future grants cover every
-- table in MARTS, and would let it read a new table before its masks are on. Here REPORTER
-- gets only USAGE; dbt grants it SELECT on the table after tagging its PII columns, which
-- masks them (10_masking.sql). HR_ADMIN reads everything, unmasked.
create schema if not exists prod.pii comment = 'dbt: driver personal data, masked for REPORTER';
alter schema prod.pii set comment = 'dbt: driver personal data, masked for REPORTER';
grant ownership on schema prod.pii to role transformer copy current grants;
grant usage  on schema prod.pii                     to role reporter;
grant usage  on schema prod.pii                     to role hr_admin;
grant select on all tables    in schema prod.pii    to role hr_admin;
grant select on future tables in schema prod.pii    to role hr_admin;

-- Me: every project role, so I can work and test as each of them
-- (e.g. compare REPORTER and HR_ADMIN when checking masking).
grant role loader      to user identifier($my_user);
grant role transformer to user identifier($my_user);
grant role hr_admin    to user identifier($my_user);


-- -----------------------------------------------------------------------------
-- 5. Service users for automation (key-pair auth only, no password possible)
-- -----------------------------------------------------------------------------
-- TYPE = SERVICE: can't log in with a password or interactively. Key pair only.
create user if not exists svc_loader
    type = service
    default_role = loader
    default_warehouse = wh_xs
    comment = 'Batch loader (ingestion/*.py)';

create user if not exists svc_dbt
    type = service
    default_role = transformer
    default_warehouse = wh_xs
    comment = 'dbt in GitHub Actions (CI and deploy)';

grant role loader      to user svc_loader;
grant role transformer to user svc_dbt;

-- After generating the key pairs locally, attach the PUBLIC keys (run by hand;
-- public keys aren't secret, but they don't need to live in the repo):
--   alter user svc_loader set rsa_public_key = 'MIIBIjANBgkq...';
--   alter user svc_dbt    set rsa_public_key = 'MIIBIjANBgkq...';


-- -----------------------------------------------------------------------------
-- 6. Check
-- -----------------------------------------------------------------------------
show grants to role loader;
show grants to role transformer;
show grants to role reporter;
show grants to role hr_admin;
