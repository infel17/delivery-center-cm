# Delivery Center — Contribution Margin per Order

An end-to-end analytics engineering project: Brazilian food & goods delivery orders
landed in Snowflake, transformed with dbt Core, governed with roles and masking
policies, shipped through GitHub Actions, and surfaced in Tableau.

**Headline metric:** contribution margin per order.

> Status: Day 1 — scaffolding. See [PROJECT_PLAN.md](PROJECT_PLAN.md) for the build plan
> and [notes.md](notes.md) for design decisions and interview prep.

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
    │  dbt: marts       fct_orders (accumulating snapshot) + dimensions
    ▼
PROD                    consumed live by Tableau as REPORTER
```

## Layers

| Layer | Location | Purpose |
|---|---|---|
| `staging` | `dbt/models/staging/` | One model per source table. Renaming, casting, deduplication, PII hashing. Views. |
| `intermediate` | `dbt/models/intermediate/` | Fan-out resolution (payments per order), grain decisions. Ephemeral/views. |
| `marts` | `dbt/models/marts/` | `fct_orders` (incremental `merge`) plus conformed dimensions. Tables. |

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
