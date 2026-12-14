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

> Status: in progress — ingestion and dbt staging.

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
| No margin, and no commission column | `margin_before_commission` with explicit, documented assumptions (K1/K2); the take rate is a Tableau parameter on top |
| No driver city; shared operator accounts unmarked | `driver_city`, `is_shared_account` |
| A static snapshot | incremental loads with late-arriving updates |

The interesting decisions are about grain (joining raw payments would inflate revenue),
the metric definition (what Delivery Center actually earns), data quality and
incremental loading, not about drawing the star. The evidence behind every decision is
in [docs/profiling/data_issues.md](docs/profiling/data_issues.md) and
[docs/data_assumptions.md](docs/data_assumptions.md).

---

## Architecture

<!-- TODO Day 3: replace with the Mermaid ERD of the star schema -->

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
PROD                    consumed live by Tableau as REPORTER
```

## Layers

| Layer | Location | Purpose |
|---|---|---|
| `staging` | `dbt/models/staging/` | One model per source table. Renaming, casting, deduplication, PII hashing. Views. |
| `intermediate` | `dbt/models/intermediate/` | Fan-out resolution (payments per order), grain decisions. Ephemeral/views. |
| `marts` | `dbt/models/marts/` | `fct_orders` (incremental `merge`: the order's facts), `fct_order_margin` (rebuilt every run: delivery cost imputation, margin, headline-metric flags) plus conformed dimensions. Tables. |

## Repo map

```
snowflake/      account setup: roles, warehouse, databases, grants, masking policies
ingestion/      Python loaders + synthetic driver PII generator
dbt/            the dbt Core project (models, macros, tests, snapshots)
.github/        CI on pull request, deploy on merge to main
docs/           screenshots and profiling output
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
#    run snowflake/00_setup.sql as ACCOUNTADMIN

# 4. Load data
python ingestion/load_snapshot.py
python ingestion/gen_drivers_pii.py
python ingestion/load_batch.py --until 2021-03-31

# 5. Transform
cd dbt
dbt deps
dbt build --target dev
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
