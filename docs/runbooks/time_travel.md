# Runbook: recovering data with Time Travel

What to do when data in Snowflake is wrong or gone, and how far back each layer can go.

## How far back

| Layer | Tables | Time Travel | Why |
|---|---|---|---|
| `RAW` | permanent | **7 days** (`00_setup.sql`) | The only layer that can't be rebuilt: in a real pipeline the source moves on |
| `RAW_SOURCE` | permanent | 1 day | Re-creatable from the Kaggle CSVs (`load_snapshot.py`, `gen_drivers_pii.py`) |
| `DEV`, `PROD` (dbt) | transient | 1 day, no Fail-safe | Rebuilt from `RAW` by every deploy; transient is dbt-snowflake's default |

Check a table's setting: `show tables like 'ORDERS' in schema raw.delivery_center;`
(column `retention_time`).

## First: do you need Time Travel at all?

- **A model fails a test.** Nothing to recover. Write-audit-publish never published it:
  `PROD.MARTS` still holds the last good version, and the failed build is in
  `PROD.MARTS_WAP` for you to look at.
- **Wrong logic reached `PROD.MARTS`** (it passed every test). The clean fix is a revert:
  `git revert` the merge, open a PR, merge it, and the deploy rebuilds from `RAW`. Use
  scenario 1 below only to restore the old numbers while that runs.
- **`RAW` is damaged.** Time Travel is the only way back: scenarios 2 and 3.

`main` is what runs in production: anything restored by hand is a stopgap until a deploy
from `main` replaces it. Write down what you did in the PR that fixes the cause.

## Scenario 1: restore the previous version of a mart

Every deploy publishes with `create or replace ... clone`, which drops the old table. A
dropped table stays restorable for its Time Travel period (1 day here).

```sql
use role transformer;
use schema prod.marts;

-- the current table and the dropped versions, newest first
show tables history like 'FCT_ORDER_MARGIN' in schema prod.marts;

-- UNDROP fails while a table of that name exists: move the bad one aside first
alter table fct_order_margin rename to fct_order_margin_bad;
undrop table fct_order_margin;     -- restores the most recently dropped version

-- check: numbers, grants (REPORTER must have SELECT), tags (dim_driver_pii only)
select count(*), sum(margin_before_commission) from fct_order_margin;
show grants on table fct_order_margin;
drop table fct_order_margin_bad;
```

For `PROD.PII.DIM_DRIVER_PII`, also check that the columns are still tagged, i.e. masked:
`select * from table(prod.information_schema.tag_references_all_columns('prod.pii.dim_driver_pii', 'table'));`

## Scenario 2: undo a DELETE or UPDATE in RAW

You need the query id of the bad statement (Snowsight → Monitoring → Query History, or
`select query_id, query_text from table(information_schema.query_history()) order by start_time desc;`).

```sql
use role loader;   -- owns the RAW tables
use schema raw.delivery_center;

-- the table as it was just before the bad statement
create table orders_restored clone orders before(statement => '<query id>');
select count(*) from orders_restored;   -- compare with: select count(*) from orders;

-- put it back under the original name; COPY GRANTS keeps TRANSFORMER's SELECT
create or replace table orders clone orders_restored copy grants;
drop table orders_restored;
```

For `drivers_pii`, the next `load_batch.py` run tags the columns again; check them now
with `tag_references_all_columns` as above.

Then rebuild what was built from the damaged rows: run **Deploy** by hand (Actions → Deploy
→ Run workflow) with **full_refresh** ticked. An incremental run only picks up rows with a
newer `_loaded_at`, so it would neither re-read the restored rows nor drop orders built
from bad ones.

## Scenario 3: a dropped table or schema

```sql
undrop table raw.delivery_center.orders;
undrop schema raw.delivery_center;
```

Within the Time Travel period, and only if nothing of that name was created since
(otherwise rename the new one first, as in scenario 1).

## Rehearsal (5 minutes, DEV only)

Safe to run in your own dev schema, e.g. before showing it live.

```sql
use role transformer;
use secondary roles none;
use schema dev.dbt_<you>_marts;

select count(*), sum(margin_before_commission) from fct_order_margin;

delete from fct_order_margin where order_status = 'CANCELED';   -- the "accident"
set bad_query = last_query_id();

select count(*) from fct_order_margin;                                 -- fewer rows
select count(*) from fct_order_margin before(statement => $bad_query); -- as it was

create transient table fct_order_margin_restored
    clone fct_order_margin before(statement => $bad_query);
create or replace transient table fct_order_margin
    clone fct_order_margin_restored copy grants;
drop table fct_order_margin_restored;

select count(*), sum(margin_before_commission) from fct_order_margin;  -- back to the start

-- and a dropped table
drop table dim_channel;
undrop table dim_channel;
```

The dev tables are transient, so clones of them must be transient too.
