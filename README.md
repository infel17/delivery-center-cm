# Delivery Center — Contribution Margin per Order

An end-to-end analytics engineering project: Brazilian food & goods delivery orders
landed in Snowflake, transformed with dbt Core, governed with roles and masking
policies, shipped through GitHub Actions, and surfaced in Tableau.

**Headline metric:** contribution margin per order.

**Business questions:**
1. What minimum commission (take rate) makes orders break even, and where is it highest?
2. Monetization diagnostics: where does Delivery Center leave money on the table, and
   what should it change? Free-delivery rules, delivery fee by distance, store plans,
   commission per channel and city, payment fees, promotion funding and cancellations,
   each with evidence and a size. The sizes assume customers and stores behave the same
   after a change, so they are upper bounds to be tested, not optimized prices.

> Status: ingestion, dbt (staging, intermediate, marts), governance (roles, masking,
> PII hashing) and CI/CD are done and run in PROD. Next: the Tableau dashboard and the
> answers to the business questions.

---

## Why this dataset

The source ([Kaggle: Brazilian Delivery Center](https://www.kaggle.com/datasets/nosbielcs/brazilian-delivery-center))
already has keys and looks like a star schema: orders with stores, channels, payments
and deliveries around them. It is a normalized export of an operational system, not an
analytics model, and most of the work is in the gap between the two:

| In the source | What this project builds |
|---|---|
| `stores → hubs`: a chain of lookups (snowflaked) | `dim_store` with the hub's attributes on it |
| `payments`, `deliveries`: several rows per order | one row per order: payments summed, one driver picked, `delivery_count` kept |
| Timestamps as text; date-part columns that disagree with them | parsed timestamps, `dim_date` |
| Lifecycle stages with gaps and out-of-order values | accumulating snapshot: milestones, durations, anomaly flags |
| No margin, and no commission column | `margin_before_commission` with explicit, documented assumptions (K1/K2), and `margin_incl_plans` with the store plan income spread over the orders (A5); the take rate is a Tableau parameter on top |
| No driver city; shared operator accounts unmarked | `driver_city`, `is_shared_account` |
| A static snapshot | incremental loads with late-arriving updates |

The interesting decisions are about grain (joining raw payments would inflate revenue),
the metric definition (what Delivery Center actually earns), data quality and
incremental loading, not about drawing the star. The evidence behind every decision is
in [docs/profiling/data_issues.md](docs/profiling/data_issues.md) and
[docs/data_assumptions.md](docs/data_assumptions.md).

---

## Architecture

### Star schema (marts)

```mermaid
erDiagram
    fct_orders ||--|| fct_order_margin : order_id
    fct_orders }o--|| dim_store : store_id
    fct_orders }o--|| dim_channel : channel_id
    fct_orders }o--|| dim_driver : driver_id
    fct_orders }o--|| dim_date : order_date
    dim_driver ||--o| dim_driver_pii : driver_id

    fct_orders {
        int order_id PK
        int store_id FK
        int channel_id FK
        int driver_id FK "-1 = unknown"
        date order_date FK "local day"
        string order_status
        timestamp order_moment_created
        timestamp order_moment_finished
        int minutes_to_dispatch
        number order_amount
        number order_delivery_fee
        number payment_fee
        number voucher_dc_amount
        int delivery_count
        int delivery_distance_meters
        boolean is_closed
        timestamp _loaded_at "incremental watermark"
    }
    fct_order_margin {
        int order_id PK
        number delivery_cost "imputed when missing"
        number margin_before_commission
        number margin_incl_plans "plus store plan income"
        boolean is_in_headline_metric
    }
    dim_store {
        int store_id PK
        string store_name
        string store_segment
        number store_plan_price
        int hub_id
        string hub_name
        string hub_city
        string hub_state
    }
    dim_channel {
        int channel_id PK
        string channel_name
        string channel_type
    }
    dim_driver {
        int driver_id PK
        string driver_modal
        string driver_type
        string driver_city
        boolean is_shared_account
        boolean is_unknown_driver
    }
    dim_driver_pii {
        int driver_id PK
        string driver_full_name
        string driver_email_hash
        string driver_phone
        string driver_cpf
        string driver_age_band
    }
    dim_date {
        date date_day PK
        date week_start_date
        string month_name
        string day_name
        boolean is_weekend
    }
```

Natural keys throughout: one source system with stable integer ids and no SCD2, so a
surrogate key would add nothing. `fct_orders` holds the order's facts (incremental
`merge`); `fct_order_margin` holds the estimates and the metric, rebuilt every run.
`dim_driver_pii` lives in its own schema, `PROD.PII`: REPORTER reads it with name, phone
and CPF masked, HR_ADMIN sees real values. Masking is tag-based: dbt tags the PII columns
with `admin.policies.pii` and the tag's masking policy does the rest. The source PII in
`RAW_SOURCE` and `RAW` carries `admin.policies.pii_source`: only the pipeline roles read it,
and only LOADER reads the PIX key. Recovery with Time Travel:
[docs/runbooks/time_travel.md](docs/runbooks/time_travel.md).

### Data flow


```
Kaggle CSVs
    │  ingestion/load_snapshot.py   (one-off: CSV -> stage -> COPY INTO)
    ▼
RAW_SOURCE              frozen snapshot of the source
    │  ingestion/load_batch.py      (watermark loader, adds _loaded_at / _batch_id)
    ▼
RAW                     append-only landing zone
    │  dbt: staging     rename, cast, dedupe, hash PII
    │  dbt: intermediate  fan-out fixes, grain decisions
    │  dbt: marts       fct_orders (accumulating snapshot), fct_order_margin + dimensions
    ▼
PROD                    MARTS consumed live by Tableau as REPORTER; PII masked unless HR_ADMIN
```

## Layers

| Layer | Location | Purpose |
|---|---|---|
| `staging` | `dbt/models/staging/` | One model per source table. Renaming, casting, deduplication, PII hashing. Views. |
| `intermediate` | `dbt/models/intermediate/` | Fan-out resolution (payments per order), grain decisions. Ephemeral/views. |
| `marts` | `dbt/models/marts/` | `fct_orders` (incremental `merge`: the order's facts), `fct_order_margin` (rebuilt every run: delivery cost imputation, margin, headline-metric flags) plus conformed dimensions. Tables. |

## CI/CD

| Workflow | When | What |
|---|---|---|
| `ci.yml` | every pull request into `main` | SQLFluff, then `dbt build` (unit and data tests, model contracts) in a throwaway `DEV.CI_PR_<n>` schema, dropped at the end. `fct_orders` starts as a zero-copy clone of production's, so the PR's incremental merge runs on real state. Required to merge. A second job runs ruff and pytest on the Python loader. |
| `deploy.yml` | every merge into `main` | `dbt source freshness`, then write-audit-publish: `dbt build --target prod` into `PROD.MARTS_WAP` / `PROD.PII_WAP`, and only if every test passes, each table is published into `PROD.MARTS` / `PROD.PII` as a zero-copy clone (grants and masks kept). Every test result is appended to `PROD.AUDIT.DBT_TEST_RESULTS`; failing rows are kept in `PROD.TEST_FAILURES`. One deploy at a time. |
| `cleanup.yml` | nightly | drops `CI_*` schemas in `DEV` older than 24 hours that a killed run left behind. |

Nobody runs dbt against `PROD` by hand: what is in `main` is what is in production.

## Repo map

```
snowflake/      account setup: roles, warehouse, databases, grants, PII tags and masking policies
ingestion/      Python loaders + synthetic driver PII generator; tests in ingestion/tests
dbt/            the dbt Core project (models, macros, tests, snapshots)
.github/        CI on pull request, deploy on merge to main
docs/           assumptions, profiling output, runbooks, screenshots
data/           Kaggle CSVs (gitignored)
```

## Running it locally

```bash
# 1. Environment
python -m venv .venv
.venv\Scripts\activate          # Windows
pip install -r requirements.txt
pre-commit install

# 2. Credentials
copy .env.example .env          # then fill in
# profiles.yml lives at ~/.dbt/profiles.yml and reads env vars — never in this repo

# 3. Snowflake account setup (once)
#    run as ACCOUNTADMIN, in order: snowflake/00_setup.sql, 10_masking.sql,
#    20_pii_hash.sql (paste a fresh random salt; it stays in Snowflake, never in the repo)

# 4. Load data
python ingestion/load_snapshot.py
python ingestion/gen_drivers_pii.py
python ingestion/load_batch.py --until 2021-03-31

# 5. Transform
cd dbt
dbt deps
dbt build --target dev

# 6. Python checks (also run in CI)
cd ..
ruff check ingestion
pytest
```

## Demo plan

<!-- TODO Day 5: 15 minutes per scored area, with where each piece of evidence lives -->

| Area | What to show | Where |
|---|---|---|
| Modeling & Architecture | | |
| Transformation | | |
| Governance | | |
| Data Insight | | |
| DataOps | | |
