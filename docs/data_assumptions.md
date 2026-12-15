# Data assumptions: Delivery Center dataset

The assumptions and handling rules this project uses. dbt YAML descriptions cite them
by ID. Evidence is in [profiling/data_issues.md](profiling/data_issues.md).

**Basis:**
- ✅ **Data-supported:** the data confirms it.
- 🟡 **Assumed:** our interpretation, not verifiable from the data.
- ⚙️ **Decision:** a handling rule we chose.

**Key** = an assumption the break-even answer is sensitive to.

| ID | Area | Assumption | Basis | Key |
|---|---|---|---|---|
| K1 | Money | Delivery Center pays the card fees (`payment_fee`) itself. Payments are made to Delivery Center, so it is the merchant on the card transaction. | 🟡 Assumed | ⚠️ |
| K2 | Money | Vouchers are funded by whoever issued them, not by Delivery Center: a voucher payment is money received, not a discount Delivery Center pays for. The exception is `VOUCHER_DC`, which counts as a Delivery Center cost. `MEAL_BENEFIT` is a meal card (money from the customer's employer), not a discount. | 🟡 Assumed. Supported for `VOUCHER`: marketplace only, 99% split with another payment, median 10 BRL, i.e. a marketplace coupon. `VOUCHER_DC` looks like prepaid credit rather than a coupon (M11) | ⚠️ |
| K3 | Money | Free delivery (`order_delivery_fee` = 0) is funded by Delivery Center: no marketplace or store reimburses the courier cost. That cost is 0.92M BRL on finished orders, twice the whole delivery gap. | 🟡 Assumed: reimbursements, if any, are not in the data | ⚠️ |
| A1 | Money | The customer pays Delivery Center the order amount + delivery fee. | ✅ Payments reconcile with amount + fee in 97% of orders | |
| A2 | Money | Delivery Center keeps the delivery fee. | ✅ The fee is part of the payments, and Delivery Center's own drivers deliver | |
| A3 | Money | `order_delivery_cost` is what Delivery Center pays to have that order delivered (the full delivery cost): to the driver for a freelancer, most likely to the logistics company for a logistic-operator driver. | 🟡 Column name only, no documentation | |
| A4 | Money | Commission = `take_rate × order_amount`, on the product value only (not the delivery fee). `take_rate` is not a data fact: on a marketplace the app takes its own commission from the store, so Delivery Center likely earns a smaller share there. dbt stores only `margin_before_commission`; `take_rate` is a Tableau parameter (per `channel_type` if needed) applied on top, so a new rate needs no dbt rebuild (decided 2026-12-13; moved from a dbt var to Tableau 2026-12-14). | 🟡 The commission isn't in the data | ⚠️ |
| A5 | Money | `store_plan_price` is a monthly subscription, charged for each local month a store has at least one headline order. Every price above 0 is a plan, the symbolic 0.01 and 1.00 included (S5); 0 or null = no plan. Only months the data covers from their first day count. `fct_order_margin.plan_income_allocated` spreads it over that month's orders, so BI can sum it for any cut, and `margin_incl_plans` = `margin_before_commission` + it: totals and the break-even take rate use `margin_incl_plans`, per-order views keep `margin_before_commission` (an order's plan share depends on how busy its store was that month). Changed 2026-12-15: Tableau used to multiply stores × the lowest price × 4, and the plan stayed out of the break-even. | 🟡 The billing period isn't stated | |
| A6 | Money | Only `PAID` payments count. `CHARGEBACK` and `AWAITING` are excluded. | ⚙️ Decision | |
| A7 | Money | All amounts are in BRL. | 🟡 Brazilian company, currency not stated | |
| A8 | Scope | The metric is contribution margin, not net profit. Fixed costs (hub rent, staff, marketing) aren't in the data and aren't modelled. | ⚙️ Scope decision | |
| A9 | Money | A store's partner tier (`dim_store.partner_tier`) is set by its average headline orders per active month over the whole data period: gold ≥ 750, silver ≥ 250, bronze below (vars `partner_tier_*_min_monthly_orders`). Active months count from the first full month (C6). Static, so a store's tier uses its later volume too: a real scheme would use the previous months only. The tiers differ in cost to serve (break-even ~1% gold, ~7% silver, ~4% bronze), so Tableau can set a commission per tier (decided 2026-12-15). | ⚙️ Decision | |
| B1 | Grain | `order_id` = `payment_order_id` = `delivery_order_id`. | ✅ 100% of rows | |
| B2 | Grain | Several payments on one order are summed per order before joining (split payment, e.g. ONLINE + VOUCHER). | ✅ / ⚙️ | |
| B3 | Grain | Several deliveries on one order = one order split into several trips, not an address change or a reassignment. Cost is already per order, and distance is taken once (not summed). | ✅ Mostly: identical distances, mostly all DELIVERED | |
| B4 | Grain | The order's driver = the driver of the last `DELIVERED` delivery that has a driver (by `delivery_id`). `delivery_count` and `driver_count` are kept on the order. | ⚙️ Decision. Refined 2026-12-13: 228 of 5,356 orders with no driver on the last delivered trip have one on an earlier trip | |
| B5 | Grain | An order with no delivery → driver = unknown member (`-1`). An order with no payment → payment fee 0, flagged. | ⚙️ Decision | |
| C1 | Status | `order_status` is the truth: canceled orders that have a `DELIVERED` delivery stay canceled. | ⚙️ Decision | |
| C2 | Status | Only `FINISHED` orders count toward the margin. The delivery cost of canceled orders (12,949 BRL on 1,195 orders, M9) is reported separately, not in the per-order margin. | ⚙️ Decision | |
| C3 | Time | Timestamps are **UTC**. Staging converts them to local time, UTC−3 (all 4 cities; Brazil had no daylight saving time in 2021), and every hour or day in a report is local. Changed 2026-12-13: it used to say "local time, no conversion". | ✅ Read as UTC, orders peak at 12:00 and 19-20:00 local and stop between 2:00 and 9:00, i.e. mall hours. Read as local, lunch would be at 15:00 and dinner at 22-23:00 | ⚠️ |
| C4 | Time | `order_moment_finished` = the order is closed in the system, not the handover to the customer. Time to dispatch (`created → delivering`) is the reliable operations measure. | ✅ Mostly: `finished` is often hours after `delivered` | |
| C5 | Time | Durations are recomputed from the timestamps, as elapsed seconds / 60 (changed 2026-12-15: `datediff('minute')` counts minute boundaries, which turns a 35-second acceptance into 1 or 0 minutes). The source `order_metric_*` columns aren't used. | ⚙️ Decision: the source has negative values | |
| C6 | Time | An order belongs to the **local** day it was created in every daily or monthly view (C3: about 9% of orders, created 00:00-02:59 UTC, move to the previous day). | ⚙️ Decision | |
| D1 | Quality | `order_amount > 3,382.66` = test or outlier order: flagged `is_amount_outlier` and excluded from the headline metric. The threshold is the far-out fence (Q3 + 3 × IQR) of ln(order_amount + 1) over all finished orders of the snapshot, fixed as the dbt var `order_amount_outlier_threshold`: a threshold recomputed per incremental batch would drift and leave old rows flagged by an older value. In production it would be recomputed periodically on a longer history, as an explicit change. | ⚙️ Decision, changed 2026-12-14 (was a fixed 5,000). The classic IQR on raw amounts (fence 242.65) would flag 22.7% of GMV, i.e. ordinary large orders | |
| D2 | Quality | Delivery distance > 50 km (var `max_plausible_delivery_meters`) is invalid: flagged `is_implausible_distance` on `fct_order_margin`, and `delivery_distance_km` / `distance_band_km` are null for it, so it is out of every distance metric. The order stays in the margin. | ⚙️ Decision | |
| D3 | Quality | An order cycle (created → finished) > 24 h (var `long_cycle_minutes`) is flagged `is_long_cycle` on `fct_order_margin`, not removed: the margin uses no timestamps. A negative duration → null, plus `has_out_of_order_timestamps` on `fct_orders` (an impossible order of stages, not a statistical outlier). | ⚙️ Decision | |
| D4 | Quality | A missing `order_delivery_cost`: with no delivered trip → 0 (the real value, nobody was paid); with a delivered trip → the median cost of the same hub and 1-km distance band (fallback: city and band, then overall), flagged `is_delivery_cost_imputed`, and kept in the headline metric (M3). | ⚙️ Decision, changed 2026-12-14 (was 0 + flag). The source writes an explicit 0 when a delivery cost nothing, and the customer paid the delivery fee on these orders, so the cost existed but was not recorded. Cost grows with distance (corr 0.57) | |
| D5 | Quality | A missing `payment_fee` → 0. | ⚙️ Decision | |
| D6 | Quality | Flagged rows stay in the tables. Only the headline metric filters them out. | ⚙️ Decision | |
| E1 | Geography | A hub is a shopping mall, and stores sit inside it. Geography is at hub level. | ✅ Hub names, shared store coordinates | |
| E2 | Dimensions | A store is identified by `store_id`, never by name (some names are shared by several stores). | ✅ | |
| E3 | Loading | `stores.csv` and `hubs.csv` are Latin-1, not UTF-8. | ✅ Detected | |
| E4 | Dimensions | Dimension attributes don't change over the 4 months. No SCD2: the loader plants no changes (decided 2026-12-13). | 🟡 There's no history in the source | |
| E5 | Geography | Deliveries and drivers stay within the hub's city. The 6 drivers who delivered in more than one city are ignored; `driver_city` = the hub city of most of the driver's deliveries. | ✅ 4,577 of 4,583 drivers work in one city; distances are local | |
| E6 | Dimensions | A driver id with an impossible workload (> 50 deliveries in a day) is a shared logistic-operator account: flagged `is_shared_account`, kept in cost and margin, excluded from per-driver metrics. Today: 25651 and 26223. | ✅ Up to 608 deliveries a day, in several cities at once | |
| F1 | Nature | The data is fictional and anonymized: results illustrate the method, not the real company. | ✅ Kaggle description | |
| F2 | Nature | The data is incomplete: totals aren't company totals. | ✅ Kaggle description | |
| F3 | Nature | Driver personal data is synthetic (Faker, fixed seed), added only to demonstrate governance. | ⚙️ Decision | |
| F4 | Nature | There is no customer data, and customers are not synthesized: a synthetic `customer_id` would invent which orders belong to one person. Skipped for now, can be revisited. | ⚙️ Decision | |
