-- =============================================================================
-- 10_masking.sql: tag-based masking for driver personal data
--
-- Run as ACCOUNTADMIN in a Snowsight worksheet, after 00_setup.sql, before the next
-- dbt run or load: dbt and the loaders tag PII columns and fail if the tags don't exist.
-- Idempotent: every statement can be re-run safely.
--
-- A column is masked because it carries a tag, not because someone attached a policy to it.
-- Each tag has one masking policy bound to it; tagging a column with it is all it takes, and
-- the tag's value says what kind of PII it is. Snowflake applies the policy to every tagged
-- column wherever it is, and a query on the tags lists all the PII in the account.
--
--   admin.policies.pii         modelled PII, PROD.PII.DIM_DRIVER_PII (tagged by dbt)
--                                HR_ADMIN (and roles above it)  real values
--                                everyone else                  name and CPF fully masked,
--                                                               phone all but the last 4 digits
--   admin.policies.pii_source  source PII, RAW_SOURCE and RAW .DRIVERS_PII (tagged by the loaders)
--                                LOADER                         real values: it copies them
--                                TRANSFORMER                    real values, except the PIX key:
--                                                               dbt needs them to build
--                                                               dim_driver_pii and the email hash
--                                everyone else                  fully masked
--
-- Tag values: name, email, phone, cpf, birth_date, payment_credential (the PIX key). The PIX
-- key is a payment credential: nothing downstream needs it, so only the role that loads it
-- can read it.
--
-- Not tagged: driver_email_hash (a salted hash, joinable on purpose) and driver_age_band
-- (an age band, not a birth date).
-- =============================================================================

use role accountadmin;
use schema admin.policies;   -- created by 00_setup.sql

-- is_role_in_session: true when the role is the primary role, a secondary role, or
-- inherited (SYSADMIN and ACCOUNTADMIN hold every project role). CURRENT_ROLE() would see
-- only the primary role and ignore the hierarchy.
-- To test as REPORTER in Snowsight run "use secondary roles none;" first: with the
-- default (ALL), your other roles still count.


-- -----------------------------------------------------------------------------
-- 1. Tags
-- -----------------------------------------------------------------------------
create tag if not exists admin.policies.pii
    allowed_values 'name', 'phone', 'cpf'
    comment = 'Modelled PII; masked unless HR_ADMIN (policy mask_pii). Value = kind of PII';

create tag if not exists admin.policies.pii_source
    allowed_values 'name', 'email', 'phone', 'cpf', 'birth_date', 'payment_credential'
    comment = 'Source PII in RAW_SOURCE / RAW; readable by the pipeline roles only (policy mask_pii_source)';


-- -----------------------------------------------------------------------------
-- 2. Masking policies, one per tag
-- -----------------------------------------------------------------------------
-- system$get_tag_on_current_column: the tag's value on the column being masked, so one
-- policy can mask a phone differently from a name.
create masking policy if not exists mask_pii
    as (val string) returns string ->
    case
        when val is null then null
        when is_role_in_session('HR_ADMIN') then val
        -- every digit but the last 4 becomes *, so any format keeps its shape:
        -- +55 37 9 7611 3483 -> +** ** * **** 3483
        when system$get_tag_on_current_column('admin.policies.pii') = 'phone'
            then regexp_replace(left(val, length(val) - 4), '[0-9]', '*') || right(val, 4)
        else '***MASKED***'
    end
    comment = 'Tag pii: real for HR_ADMIN; phone partly, everything else fully masked';

create masking policy if not exists mask_pii_source
    as (val string) returns string ->
    case
        when val is null then null
        when is_role_in_session('LOADER') then val
        when system$get_tag_on_current_column('admin.policies.pii_source') = 'payment_credential'
            then '***MASKED***'
        when is_role_in_session('TRANSFORMER') then val
        else '***MASKED***'
    end
    comment = 'Tag pii_source: real for LOADER; for TRANSFORMER too, except the payment credential';

-- "create ... if not exists" leaves an existing policy as it is. To change its logic, use
-- "alter masking policy <name> set body -> ...": "create or replace" fails while in use.


-- -----------------------------------------------------------------------------
-- 3. Bind each policy to its tag (once: a second SET fails, so check first)
-- -----------------------------------------------------------------------------
declare
    bound integer;
begin
    select count(*) into :bound
    from table(admin.information_schema.policy_references(
        ref_entity_name => 'admin.policies.pii', ref_entity_domain => 'tag'));
    if (bound = 0) then
        alter tag admin.policies.pii set masking policy admin.policies.mask_pii;
    end if;

    select count(*) into :bound
    from table(admin.information_schema.policy_references(
        ref_entity_name => 'admin.policies.pii_source', ref_entity_domain => 'tag'));
    if (bound = 0) then
        alter tag admin.policies.pii_source set masking policy admin.policies.mask_pii_source;
    end if;
    return 'tags bound to their masking policies';
end;


-- -----------------------------------------------------------------------------
-- 4. Grants: who may tag, nobody but ACCOUNTADMIN may change a tag or a policy
-- -----------------------------------------------------------------------------
-- Separation of duties: the roles that build tables can put a tag on a column they own,
-- and so mask it, but can't change what the mask does or unbind it from the tag.
grant usage on database admin        to role transformer;
grant usage on schema admin.policies to role transformer;
grant apply on tag admin.policies.pii to role transformer;

grant usage on database admin        to role loader;
grant usage on schema admin.policies to role loader;
grant apply on tag admin.policies.pii_source to role loader;


-- -----------------------------------------------------------------------------
-- 5. Tag the source tables that already exist
-- -----------------------------------------------------------------------------
-- The loaders tag drivers_pii whenever they create it (ingestion/utils/pii_tags.py, the
-- same columns and values as here); this covers tables created before tags existed.
-- ACCOUNTADMIN holds the global APPLY TAG privilege, so it can tag a table LOADER owns.
alter table if exists raw_source.delivery_center.drivers_pii modify
    column driver_full_name set tag admin.policies.pii_source = 'name',
    column driver_email set tag admin.policies.pii_source = 'email',
    column driver_phone set tag admin.policies.pii_source = 'phone',
    column driver_cpf set tag admin.policies.pii_source = 'cpf',
    column driver_birth_date set tag admin.policies.pii_source = 'birth_date',
    column driver_pix_key set tag admin.policies.pii_source = 'payment_credential';

alter table if exists raw.delivery_center.drivers_pii modify
    column driver_full_name set tag admin.policies.pii_source = 'name',
    column driver_email set tag admin.policies.pii_source = 'email',
    column driver_phone set tag admin.policies.pii_source = 'phone',
    column driver_cpf set tag admin.policies.pii_source = 'cpf',
    column driver_birth_date set tag admin.policies.pii_source = 'birth_date',
    column driver_pix_key set tag admin.policies.pii_source = 'payment_credential';


-- -----------------------------------------------------------------------------
-- 6. Migration from column-attached policies (earlier versions of this script)
-- -----------------------------------------------------------------------------
-- dbt used to attach mask_string_full and mask_phone_partial to each column. Once a deploy
-- with tags has run, no column uses them; check, then drop them (a policy still attached
-- can't be dropped, so the DROP fails safely if one is):
--   select * from table(prod.information_schema.policy_references(
--       ref_entity_name => 'prod.pii.dim_driver_pii', ref_entity_domain => 'table'));
--   drop masking policy if exists admin.policies.mask_string_full;
--   drop masking policy if exists admin.policies.mask_phone_partial;


-- -----------------------------------------------------------------------------
-- Check
-- -----------------------------------------------------------------------------
show tags in schema admin.policies;
show masking policies in schema admin.policies;
-- Every tagged column in the account (ACCOUNT_USAGE lags by up to 2 hours):
--   select object_database, object_schema, object_name, column_name, tag_name, tag_value
--   from snowflake.account_usage.tag_references
--   where tag_name in ('PII', 'PII_SOURCE') order by 1, 2, 3, 4;
-- One table, without the lag:
--   select * from table(prod.information_schema.tag_references_all_columns(
--       'prod.pii.dim_driver_pii', 'table'));
