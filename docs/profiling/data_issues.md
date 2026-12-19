# Data issues and inconsistencies: Delivery Center CSVs

Source: Kaggle `nosbielcs/brazilian-delivery-center` (license: copyright-authors, so the
CSVs are never committed). Profiled on 2026-12-10 with `ingestion/profile_csvs.py`.
All numbers below come from [profiling_report.md](profiling_report.md), plus a few
ad-hoc checks noted inline.

**Overall:** the data is structurally clean. There are no duplicate rows and no
duplicate or null primary keys, and no foreign key points to a missing parent.
The problems are about **meaning**: missing revenue for the metric, unreliable
lifecycle timestamps, ambiguous multi-row relationships, and a few absurd outliers.

---

## Context: what the business is

- **Hubs are shopping malls.** Every hub is named "… SHOPPING", and in Brazil a
  "shopping" is a mall.
- **Stores are shops inside those malls.**
- **Delivery Center sells their products on marketplaces and its own channels.** In
  `channels.channel_type`, MARKETPLACE has 26 channels and OWN CHANNEL has 14
  (e.g. WhatsApp, phone).
- **Its drivers deliver from the mall.**

The Kaggle description says the data is fictional ("de forma fictícia"), incomplete
and anonymized under LGPD (Brazil's data-protection law). It was published as a
challenge for data teams.

## Decision: the metric (decided 2026-12-10)

| | Value (FINISHED orders) |
|---|---|
| Sum of `order_delivery_fee` | 2.19M |
| Sum of `order_delivery_cost` | 2.62M |
| Sum of `payment_fee` | 0.75M |
| Fee − cost − payment fees | **−1.19M** |
| Orders where that is negative | **68.2%** (median −2.39) |

**What's missing:** the dataset has **no commission or take-rate column**, which is
how the platform actually earns on `order_amount`. `store_plan_price` is a store
subscription. Assuming it's monthly, it adds about 83k BRL over 4 months, which
covers only 7% of the gap.

**Decision:**
```
margin_before_commission = delivery_fee − delivery_cost − payment_fee − voucher_dc   (dbt)
margin_incl_plans        = margin_before_commission + store plan income (A5)  (dbt)
contribution_margin      = take_rate × order_amount + margin_incl_plans        (Tableau)
```
dbt stores `margin_before_commission` and `margin_incl_plans` (the plan income spread
over the orders, added 2026-12-15; the break-even uses it). `take_rate` is a Tableau
parameter, documented as an assumption, not a fact.

**Business question:** *what minimum take rate makes orders break even, and where is
it highest?*
- Overall: 3.37% with store plan income (3.60% without), recomputed 2026-12-15 with the
  current rules (D1 threshold, D4 imputation, A5 plans).
- By city: Curitiba 8.6%, Porto Alegre 4.7%, São Paulo 3.1%, Rio 2.7%.

**Sensitivity:**
- The data-quality decisions below (outliers, missing costs, canceled orders) move
  the break-even by ≤ 0.15 pp.
- **Our assumption: Delivery Center pays the card fees (`payment_fee`) itself.**
  Payments are made to Delivery Center, so it is the merchant on the card
  transaction. The data doesn't say whether the fee is passed on to the store. If
  the store paid them, the break-even would be 1.24%.
- **Our assumption: vouchers are funded by their issuer.** Only `VOUCHER_DC` counts
  as a Delivery Center cost. If Delivery Center funded every plain `VOUCHER`
  payment, the break-even would be about 2 pp higher.
- Both are documented as K1 and K2 in [../data_assumptions.md](../data_assumptions.md)
  and with the metric in dbt.
- **Supported by the data, not assumed:** Delivery Center receives the delivery fee.
  Payments = order amount + delivery fee (M2, 97% of orders), and its own drivers
  deliver.

---

## Issues by area

Severity: **High** = changes model design or metric results. **Medium** = needs a
rule in staging or intermediate. **Low** = clean up or document.

IDs here (G, T, P, M, R, S) never reuse a letter of [data_assumptions.md](../data_assumptions.md)
(K, A, B, C, D, E, F), so a bracketed ID in the code points to exactly one row.

### Grain and relationships

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| G1 | **Several payments per order** (mostly ONLINE + VOUCHER) | 48,818 orders (13.2%), up to 9 payments | High | `int_payments_per_order`: aggregate to one row per order *before* joining. Joining raw payments would inflate revenue. |
| G2 | **Several deliveries per order** | 18,724 orders (5.1%), up to 8; 8,716 of them have several drivers | High | Not a changed address: all deliveries of an order have an identical distance (18,722 of 18,724). Rarely a reassignment: only ~160 include a CANCELLED delivery. Most likely a large order split into several trips (higher amount and cost, more common for GOOD). Delivery *cost* is on the order, so no summing is needed for money. Take the distance once, never summed. For `driver_id` on `fct_orders`, pick one driver (e.g. the last DELIVERED delivery) and keep `delivery_count`. Discuss a bridge table as the alternative. |
| G3 | **Orders with no payment** | 18,665 (5.1%): 16,971 canceled, **1,694 finished** | Medium | Left join. Finished orders with no payment get a payment fee of 0, a flag, and a test with a warning threshold. |
| G4 | **Orders with no delivery** | 10,345 (2.8%): 7,668 canceled, 2,677 finished | Medium | Left join. Probably store pickup or store-run delivery. Driver = unknown member (`-1`). |
| G5 | `payment_order_id` / `delivery_order_id` on orders | Equal to `order_id` in 100% of rows | Low | Drop them in staging. Join on `order_id`. Add a test that they stay equal. |

### Order status and lifecycle timestamps

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| T1 | **`order_moment_delivered` is almost always empty** | 94.7% null, even for FINISHED orders (filled for 18% of own-channel orders, 4% of marketplace orders) | High | It and `finished` are different events. `delivered` = the driver confirms the handover. `finished` = the order is closed in the system: a median of 54 minutes after `delivered`, but 23+ hours later for 10% of orders. Use `created → delivering` (time to dispatch) as the reliable operations measure. Use `finished` as the end of the lifecycle, and flag cycles > 24 h. |
| T2 | **Skipped stages**: a later timestamp is filled while an earlier one is empty | e.g. 52,556 finished orders without `in_expedition`, 28,139 without `collected` | Medium | Durations are null when either end is missing (never treated as 0). Accumulating snapshot: each milestone is nullable. `fct_orders` keeps only the five stages its durations use (created, accepted, ready, delivering, finished); `collected` and `in_expedition` stay in staging, `delivered` too (T1). |
| T3 | **Out-of-order timestamps** | ready < accepted: 2,963 (0.86%); in_expedition < collected: 881; finished < created: 144 | Medium | Keep the raw values. Compute durations only when they're ≥ 0; otherwise null + `has_out_of_order_timestamps` flag. |
| T4 | **Canceled orders that look delivered** | 2,204 canceled orders have a DELIVERED delivery; 1,362 of them have a `finished` timestamp | Medium | Trust `order_status` (the business status) and exclude them from margin. Count them in a data-quality test (warn). |
| T5 | Created-date part columns disagree with `order_moment_created` | day: 2, hour: 3 | Low | Drop the part columns and derive them from the timestamp (single source of truth). |
| T6 | Timestamps are text in the US 12-hour format `1/1/2021 12:01:36 AM` | all rows; 0 parse failures | Low | `to_timestamp_ntz(col, 'MM/DD/YYYY HH12:MI:SS AM')` in staging. No timezone is given. The hourly pattern shows they are UTC (T8): convert to UTC−3 in staging. |
| T7 | Events run past the data window | created ends 2021-04-30; finished goes to 2021-05-07 | Low | Expected (late-arriving updates). This is exactly what the incremental lookback has to catch. |
| T8 | **Timestamps are UTC, not local time** | read as local, lunch peaks at 15:00 and dinner at 22-23:00, and 9% of orders fall at 0-2 AM; read as UTC−3, the peaks are 12:00 and 19-20:00 and activity follows mall hours | High | Convert with `convert_timezone('UTC', 'America/Sao_Paulo', ts)` in staging. Order day, hour and month are local (C3, C6). The local data window is 2020-12-31 21:00 to 2021-04-30 21:00. |
| T9 | **A few stores don't record some lifecycle stages** | Finished orders: `collected` and `in_expedition` null in 100% of store 978 (3,774 orders) and store 912 (2,093), 86% of store 1029 (3,316); `in_expedition` and `ready` null in 87-100% of store 377 (620). Hub ELIXIR SHOPPING and channel LONDON PLACE look high only because stores 978 and 1029 are almost all of their orders: one store-level effect, not three. These stores explain 31% of the null `collected`; the other 69% is spread over many stores | Low | Store-level: these stores don't record the stage. Keep timestamps null (no imputation), so a duration is null when one end is missing. The margin metric uses no lifecycle timestamps, so it is unaffected. A per-store operations ranking must exclude stages a store doesn't record. Evidence: `docs/profiling/null_patterns.py`. |

### Pre-computed duration metrics (`order_metric_*`)

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| P1 | Negative durations | paused_time: 176 (min −2,728), transit_time: 206 | Medium | Don't trust them. Recompute durations from the timestamps in dbt. |
| P2 | Absurd maxima | cycle_time max 154,277 min (107 days); p99 is 2,710 min | Medium | Flag cycles > 24 h as outliers instead of deleting them. |
| P3 | `cycle_time` doesn't always match finished − created | 94.6% agree within 1 minute | Low | Another reason to recompute. A test can compare the two. |
| P4 | Typo in a column name: `order_metric_expediton_speed_time` | n/a | Low | Rename in staging. |

### Money

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| M1 | **Extreme order amounts** that look like test orders | max 1,788,306.11 (canceled); 100,000.11 / 25,000 / 20,000 finished with a fee of 0; 63 orders > 5,000 | High | `is_amount_outlier` flag (> 3,382.66, the log-scale IQR far-out fence, D1) and exclusion from the headline metric. |
| M2 | Payments add up to `order_amount + delivery_fee` | 97.07% match within 0.01 | Info | Confirms the customer pays both to the platform. A reconciliation test with a tolerance; investigate the 3%. |
| M3 | `order_delivery_cost` null | 7,205 (finished: 1.7%). Of the 6,000 finished: 2,653 have no delivery (cost 0 is right), 3,347 have a delivery (truly missing) | Medium | No delivered trip → 0. Delivered trip → impute the median cost of the same hub and 1-km distance band, flag `is_delivery_cost_imputed` (D4). Not random: 45% of the delivered ones are in 3 stores, 70% have no driver (T9). |
| M4 | Delivery fee = 0 | 35.6% of finished orders (GOOD stores: 62%) | Info | Real business behaviour (free delivery). For GOOD stores the free share rises with order size: 41% at 50–75 BRL, ~76% above 150, which suggests a soft "free above ~100 BRL" rule. For FOOD it falls with size, which suggests promotions. It depends on the channel (CHOCO PLACE 90% free) and is mostly not a store policy: only 8% of free orders come from always-free stores. It's the main driver of negative delivery margin, which makes it a good insight for the dashboard. |
| M5 | `payment_fee` null | 175 | Low | Treat as 0 (vouchers and benefits have 0 fee) and flag it. |
| M6 | Payment status other than PAID | CHARGEBACK 438, AWAITING 15 | Low | Count only PAID toward revenue. Expose chargebacks as their own measure. |
| M7 | Zero amounts | 764 orders, 125 payments | Low | Keep them, with an `accepted_range` test (≥ 0). |
| M8 | `order_amount` / `payment_amount` currency | Not stated (BRL) | Low | Document as BRL. |
| M9 | Canceled orders that still carry a delivery cost | 1,195 orders, 12,949 BRL; almost all already collected by a driver | Low | A real cost the per-order margin ignores (C2). Report it as a separate "cost of cancellations" measure. |
| M10 | `MEAL_BENEFIT` payments never have a fee | 0 on all 6,687 payments (424k BRL) | Low | Meal-card networks usually charge merchants several percent, so the fee is probably missing, not 0. Keep 0 (the data), document that payment fees are understated for these orders. |
| M11 | `VOUCHER_DC` pays whole orders, not discounts | 465 payments, 39k BRL; median 70.95, 93% not split, 56% with a fee | Low | Looks like prepaid credit, not a coupon. K2 counts it as a Delivery Center cost; the amount is too small to change the answer. Document the doubt. |

### Deliveries and drivers

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| R1 | Deliveries with no driver | 15,886 (4.2%), of which 8,601 are DELIVERED. All 7,253 CANCELLED trips have no driver (canceled before assignment); the delivered ones are over-represented in stores 978 and 1029 (~1/3 of their trips) | Medium | `-1` unknown-driver member in `dim_driver`. A `not_null` test with severity *warn* rather than error. |
| R2 | Impossible distances | max 7,251 km; 509 deliveries > 50 km (437 of them > 1,000 km, only ~10 at 50-100 km); 11 deliveries of 0 m; 73 null | Medium | Flag > 50 km as an outlier. Don't feed them into per-km metrics. |
| R3 | Drivers who never deliver | 241 of 4,824 | Info | Fine for a dimension. |
| R4 | Status `DELIVERING` left open | 223 deliveries | Low | In-flight or abandoned. Accepted value. |
| R5 | A logistic-operator driver on a bicycle | 1 of 885 operators (all others are MOTOBOY) | Info | Probably a data-entry error. Keep as is; too small to matter. |
| R6 | **Two driver ids are shared logistic-operator accounts** (25651, 26223) | 19,488 deliveries (5.4% of deliveries with a driver); up to 608 a day, in several cities at once | Medium | Keep them for cost and margin: the deliveries are real. Flag `is_shared_account` in `dim_driver` and exclude them from per-driver metrics (deliveries per driver, driver rankings). Detect by rule (e.g. > 50 deliveries in a day) rather than hard-coded ids, with a test. |

### Stores, hubs and channels

| # | Issue | Size | Severity | Handling |
|---|---|---|---|---|
| S1 | **`stores.csv` and `hubs.csv` are Latin-1, not UTF-8** | e.g. `SÃO PAULO` | High (for loading) | Set `ENCODING = 'ISO-8859-1'` in the Snowflake file format for these two files, or the accents get corrupted. |
| S2 | Store names with trailing spaces | 887 of 951 | Low | `trim()` in staging. |
| S3 | Store names shared by several store IDs | 148 names | Info | Chains or brands. Never join or group by name; always use `store_id`. |
| S4 | Many stores share coordinates | 883 stores share coordinates with another store; 291 have exactly their hub's coordinates; 16 are null | Info | Expected: stores are shops inside a mall (hub). Use hub-level geography. The hub "HUBLESS SHOPPING" turned out to be 1 store with 5 orders: a tiny hub, not a special case. |
| S5 | `store_plan_price` null or odd | 115 null; 0.01 on 3 stores, 1.00 on 6 (one chain), 19.90 on 1 | Low | Not test data: busy, real stores (store 656: 2,283 finished orders at 0.01), so symbolic plans on special terms. Every price > 0 is a plan (A5); 0 or null = no plan. Checked 2026-12-15. |
| S6 | Unused channel | 1 of 40 | Info | Fine for a dimension. |
| S7 | Store coordinates far from the store's hub | median 86 m, p95 2.4 km, max 1,113 km (found 2026-12-13) | Low | Broken coordinates. Store coordinates aren't used; geography comes from the hub (E1). |

---

## What this means for the build

- **Loader (Day 2):** set the Latin-1 encoding for stores and hubs (S1).
- **Staging:** parse timestamps (T6), trim names (S2), rename the typo (P4), drop the
  redundant keys and date-part columns (G5, T5). Hashing driver PII still applies.
- **Intermediate:**
  - roll payments up per order, PAID only (G1, M6)
  - choose the primary driver and count deliveries per order (G2)
- **`fct_orders`** (incremental, facts only):
  - recompute durations from the timestamps (P1–P3)
  - add flags `has_out_of_order_timestamps` and `is_canceled_but_delivered` (T3, T4)
- **`fct_order_margin`** (rebuilt every run, built on `fct_orders`):
  - impute the missing delivery cost, flag `is_delivery_cost_imputed` (M3, D4)
  - `margin_before_commission`, flag `is_amount_outlier` (M1)
  - the headline metric excludes flagged rows, and the rows stay in the table
- **Tests:**
  - payment reconciliation with a tolerance (M2)
  - accepted values for the statuses
  - `relationships` tests for every foreign key (all 0 orphans today, so they guard regressions)
  - warn-level tests for the known gaps (G3, R1, T4)
- **Metric:** `take_rate` Tableau parameter; break-even computed as `sum / sum` at the level shown
  (an average of per-order ratios gives 66%, which is wrong). Store-level views need a
  minimum order count: 420 of 880 stores have fewer than 30 finished orders.
