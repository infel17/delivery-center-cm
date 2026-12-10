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
| K2 | Money | Vouchers are funded by whoever issued them, not by Delivery Center: a voucher payment is money received, not a discount Delivery Center pays for. The exception is `VOUCHER_DC`, which counts as a Delivery Center cost. `MEAL_BENEFIT` is a meal card (money from the customer's employer), not a discount. | 🟡 Assumed from the payment-method names | ⚠️ |
| A1 | Money | The customer pays Delivery Center the order amount + delivery fee. | ✅ Payments reconcile with amount + fee in 97% of orders | |
| A2 | Money | Delivery Center keeps the delivery fee. | ✅ The fee is part of the payments, and Delivery Center's own drivers deliver | |
| A3 | Money | `order_delivery_cost` is what Delivery Center pays the driver for that order (the full delivery cost). | 🟡 Column name only, no documentation | |
| A4 | Money | Commission = `take_rate × order_amount`: one rate for all orders, on the product value only (not the delivery fee). `take_rate` is a dbt var, not a data fact. | 🟡 The commission isn't in the data | ⚠️ |
| A5 | Money | `store_plan_price` is a monthly subscription, charged for each month a store has at least one order. It's kept out of the per-order margin and reported separately. | 🟡 The billing period isn't stated | |
| A6 | Money | Only `PAID` payments count. `CHARGEBACK` and `AWAITING` are excluded. | ⚙️ Decision | |
| A7 | Money | All amounts are in BRL. | 🟡 Brazilian company, currency not stated | |
| A8 | Scope | The metric is contribution margin, not net profit. Fixed costs (hub rent, staff, marketing) aren't in the data and aren't modelled. | ⚙️ Scope decision | |
| B1 | Grain | `order_id` = `payment_order_id` = `delivery_order_id`. | ✅ 100% of rows | |
| B2 | Grain | Several payments on one order are summed per order before joining (split payment, e.g. ONLINE + VOUCHER). | ✅ / ⚙️ | |
| B3 | Grain | Several deliveries on one order = one order split into several trips, not an address change or a reassignment. Cost is already per order, and distance is taken once (not summed). | ✅ Mostly: identical distances, mostly all DELIVERED | |
| B4 | Grain | The order's driver = the driver of the last `DELIVERED` delivery. `delivery_count` is kept on the order. | ⚙️ Decision | |
| B5 | Grain | An order with no delivery → driver = unknown member (`-1`). An order with no payment → payment fee 0, flagged. | ⚙️ Decision | |
| C1 | Status | `order_status` is the truth: canceled orders that have a `DELIVERED` delivery stay canceled. | ⚙️ Decision | |
| C2 | Status | Only `FINISHED` orders count toward the margin. The delivery cost of canceled orders is ignored. | ⚙️ Decision | |
| C3 | Time | Timestamps are local Brazil time (UTC−3), with no timezone conversion. | 🟡 No timezone is given | |
| C4 | Time | `order_moment_finished` = the order is closed in the system, not the handover to the customer. Time to dispatch (`created → delivering`) is the reliable operations measure. | ✅ Mostly: `finished` is often hours after `delivered` | |
| C5 | Time | Durations are recomputed from the timestamps. The source `order_metric_*` columns aren't used. | ⚙️ Decision: the source has negative values | |
| C6 | Time | An order belongs to the day it was created in every daily or monthly view. | ⚙️ Decision | |
| D1 | Quality | `order_amount > 5,000` = test or outlier order: flagged and excluded from the headline metric. | ⚙️ Decision | |
| D2 | Quality | Delivery distance > 50 km is invalid: flagged and excluded from distance metrics. | ⚙️ Decision | |
| D3 | Quality | An order cycle > 24 h is flagged. A negative duration → null, plus `has_timestamp_anomaly`. | ⚙️ Decision | |
| D4 | Quality | A missing `order_delivery_cost` → 0, plus `is_missing_delivery_cost`. | ⚙️ Decision | |
| D5 | Quality | A missing `payment_fee` → 0. | ⚙️ Decision | |
| D6 | Quality | Flagged rows stay in the tables. Only the headline metric filters them out. | ⚙️ Decision | |
| E1 | Geography | A hub is a shopping mall, and stores sit inside it. Geography is at hub level. | ✅ Hub names, shared store coordinates | |
| E2 | Dimensions | A store is identified by `store_id`, never by name (some names are shared by several stores). | ✅ | |
| E3 | Loading | `stores.csv` and `hubs.csv` are Latin-1, not UTF-8. | ✅ Detected | |
| E4 | Dimensions | Dimension attributes don't change over the 4 months. SCD2 changes are planted for the demo only. | 🟡 There's no history in the source | |
| F1 | Nature | The data is fictional and anonymized: results illustrate the method, not the real company. | ✅ Kaggle description | |
| F2 | Nature | The data is incomplete: totals aren't company totals. | ✅ Kaggle description | |
| F3 | Nature | Driver personal data is synthetic (Faker, fixed seed), added only to demonstrate governance. | ⚙️ Decision | |
