# Delivery Center: Contribution Margin per Order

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

## Results

Full write-up, with the sizes, forecast, risks and limits: [docs/results.md](docs/results.md).

- **Break-even commission is 3.37% of order value.** Without commission, orders lose
  1.16M BRL on 34.53M of order value (Jan-Apr 2021). It is highest in Curitiba (8.59%),
  where 70% of deliveries are free.
- **Free delivery is the main cause.** Delivery Center pays 935K for couriers on free
  deliveries; paid deliveries already earn +470K above the courier cost.
- **One rate doesn't fit everyone.** Stores fall into partner tiers by their average
  orders per active month: Gold 750 or more (30 stores, 50% of order value), Silver 250 to
  749 (76 stores), Bronze under 250 (773 stores). Gold breaks even at 1.13%, Silver at
  7.26%, Bronze at 3.94%: the tiers differ in how many free deliveries they give, not
  only in volume.

## Proposal

A commission per partner tier (Gold 2%, Silver 3%, Bronze 3.5%), a monthly allowance of
free deliveries paid by Delivery Center (200 / 50 / 20) with paid top-ups above it, and a
km charge above 6 km. Under these terms Jan-Apr 2021 would have earned **+433K BRL** if
stores buy a top-up for every free delivery above the allowance (95% interval over
stores: +247K to +630K).

Terms per tier, risks and limits: [docs/results.md](docs/results.md).

## Dashboard

The Tableau workbook reads `PROD.MARTS` live as REPORTER, so it isn't published; these
are screenshots of three of its five pages, January to April 2021, all filters open.

![Overview: orders, order value, revenue, cost and margin; orders and margin per week; an average order](docs/screenshots/01_overview.png)

![Commission: break-even commission by channel type, city, store segment, channel and partner tier](docs/screenshots/02_commission.png)

![Recommendation: the first step and the full system, and the terms per partner tier](docs/screenshots/03_recommendation.png)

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
| No personal data on drivers or customers | synthetic driver PII (`drivers_pii`, generated with Faker), hashed and masked in `dim_driver_pii`, to show governance |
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

ELT, not ETL: data lands in Snowflake as raw text, and every transformation runs inside
the warehouse in dbt, where it is tested, versioned and documented.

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

What would change with more data or a live source (SCD2 and surrogate keys, a monthly
partner tier, an incremental margin table): [docs/scaling.md](docs/scaling.md).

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
docs/           results, assumptions, profiling output, runbooks, dashboard screenshots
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
# profiles.yml lives at ~/.dbt/profiles.yml and reads env vars; it is never in this repo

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

About 15 minutes per area, with where each piece of evidence lives.

| Area | What to show | Where |
|---|---|---|
| Modeling & Architecture | The gap between the source and the model; the star schema and its grain (one row per order, payments summed, one driver picked); natural keys; facts split from estimates (`fct_orders` vs `fct_order_margin`); the metric definition and its assumptions | [Why this dataset](#why-this-dataset), [Star schema](#star-schema-marts), [docs/profiling/data_issues.md](docs/profiling/data_issues.md), [docs/data_assumptions.md](docs/data_assumptions.md) |
| Transformation | Staging → intermediate → marts; the payment fan-out fix; the accumulating snapshot with milestones and anomaly flags; delivery cost imputation; incremental `merge` with late-arriving updates; unit tests, contracts and the reconciliation test | [dbt/models/](dbt/models/), [int_payments_per_order.sql](dbt/models/intermediate/int_payments_per_order.sql), [fct_orders.sql](dbt/models/marts/fct_orders.sql), [fct_order_margin.sql](dbt/models/marts/fct_order_margin.sql), [_marts__unit_tests.yml](dbt/models/marts/_marts__unit_tests.yml), [assert_fct_orders_reconciles.sql](dbt/tests/assert_fct_orders_reconciles.sql) |
| Governance | Roles and grants; PII hashed in staging; tag-based masking (REPORTER sees masked, HR_ADMIN sees real values) in `PROD.PII`; source PII readable only by pipeline roles; the dashboard reads no PII; Time Travel recovery | [snowflake/00_setup.sql](snowflake/00_setup.sql), [10_masking.sql](snowflake/10_masking.sql), [20_pii_hash.sql](snowflake/20_pii_hash.sql), [apply_pii_tags.sql](dbt/macros/apply_pii_tags.sql), [_marts__exposures.yml](dbt/models/marts/_marts__exposures.yml), [docs/runbooks/time_travel.md](docs/runbooks/time_travel.md) |
| Data Insight | The break-even commission overall and by city, channel and partner tier; where the 1.16M loss comes from; the per-tier proposal and its forecast, risks and limits | Tableau dashboard (live on `PROD.MARTS`; [screenshots](#dashboard)), [docs/results.md](docs/results.md) |
| DataOps | A pull request through CI (SQLFluff, `dbt build` in a throwaway schema cloned from production, ruff, pytest); deploy with write-audit-publish; test results in `PROD.AUDIT`; nightly cleanup; source freshness | [.github/workflows/](.github/workflows/), [write_audit_publish.sql](dbt/macros/write_audit_publish.sql), [log_test_results.sql](dbt/macros/log_test_results.sql), [ingestion/load_batch.py](ingestion/load_batch.py) |
