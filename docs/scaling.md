# What would change with more data or a live source

The project runs on a static Kaggle snapshot: four months, ~369K orders, one source system.
Several choices are right for that size and would change in production. Each item says
what is done today, why, and what would replace it.

## Store history: SCD2 and a surrogate key

**Today:** `dim_store` has one row per store and natural keys. The source has no attribute
history (E4), so a version table would hold one version per store.

**At scale:** with a live source, a store changes its plan, hub, city or name over time.
- `dim_store` becomes SCD2 (a dbt snapshot on the source stores), with `valid_from` /
  `valid_to` and one surrogate key, `store_sk`, per version.
- Per attribute: hub, city and plan price keep history; the name is overwritten (SCD1),
  or kept as `current_store_name` on every version.
- `fct_orders` gets `store_sk` at load time, joined on the version valid at
  `order_moment_created`.
- The other dimensions keep natural keys until they need history too.

## Partner tier by month

**Today:** one tier per store over the whole period (A9), so a store's tier uses its later
volume too.

**At scale:** a tier per store and month, from the previous months' volume only, stored
on the fact as `partner_tier_at_order`. No snapshot needed: the tier is derived from facts
and can be recomputed. The cuts (750 / 250 orders a month) stay fixed numbers, reviewed
as an explicit decision when the business grows.

## `fct_order_margin`: incremental with a periodic rebuild

**Today:** rebuilt every run. The delivery cost estimates (hub x distance medians), the
var thresholds and the margin formula can change old rows, and a rebuild keeps all
history on one version. At ~369K rows it takes seconds.

**At scale:**
- Incremental on `order_id`, for the orders `fct_orders` changed in the run.
- Delivery cost estimates frozen per month, so an incremental run doesn't need to move
  old rows.
- A full rebuild on a schedule (weekly or monthly) and whenever an estimate, a threshold
  or the formula changes.
