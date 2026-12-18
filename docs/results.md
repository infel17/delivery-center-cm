# Results: commission, free delivery and a monetization proposal

What the data says about the project's two business questions, and what Delivery Center
should change.

**Summary**

- **Break-even commission is 3.37%.** Without commission, orders lose 1.16M BRL on 34.53M
  of order value (Jan-Apr 2021): 3.22% on marketplaces, 4.00% on own channels. It is
  highest in Curitiba (8.59%), where 70% of deliveries are free.
- **Free delivery is the main cause.** Delivery Center pays 935K for couriers on free
  deliveries; paid deliveries already earn +470K above the courier cost.
- **One rate doesn't fit everyone.** Gold stores break even at 1.13% commission, Silver at
  7.26%, Bronze at 3.94%: a single rate makes the best partners pay for the others.
- **Proposal:** a commission per tier (Gold 2%, Silver 3%, Bronze 3.5%), a monthly number
  of free deliveries paid by Delivery Center (200 / 50 / 20), above it a top-up the store
  buys (R$7.00 a delivery for Silver, R$8.50 for Gold and Bronze), today's plans end, a km
  charge above 6 km.
- **Forecast:** under these terms, and if stores buy a top-up for every free delivery
  above the allowance, January to April 2021 would have earned **+433K BRL** (about +108K
  a month; 95% interval over stores: +247K to +630K).
- **Main risk:** Silver stores pay much more for the free deliveries they give, and some
  may leave. Keeping today's terms is riskier: with no commission and no limit on free
  deliveries, orders lose 3.37% of GMV.

## 1. About Delivery Center

Delivery Center is a Brazilian delivery company that works out of shopping malls. Each
mall is a **hub**: 32 hubs in São Paulo, Rio de Janeiro, Porto Alegre and Curitiba.
Restaurants (FOOD) and shops (GOOD) inside a hub are its **stores**.

How an order works:

1. A customer orders from a store through a **channel**: a marketplace (a food app, 26
   channels) or one of Delivery Center's own channels (WhatsApp, its own site; 14
   channels).
2. The customer pays Delivery Center the order value plus the delivery fee. The delivery
   fee can be 0: a free delivery.
3. A Delivery Center courier collects the order at the hub and delivers it. Couriers are
   freelancers or come from logistics companies, mostly on motorbikes.

Where the money comes from:

- **Commission:** a share of the order value that the store pays Delivery Center (the
  take rate). The data has no commission, and we assume Delivery Center charges none
  today (A4). The proposal introduces one.
- **Delivery fee:** paid by the customer, kept by Delivery Center (A1, A2).
- **Store plans:** a monthly subscription some stores pay (A5).

Where it goes:

- **Courier cost:** paid for every delivery, free ones included (A3, K3).
- **Payment (bank) fees:** Delivery Center is the merchant on the card payment (K1).
- **Delivery Center vouchers:** discounts Delivery Center funds itself (K2).

The contribution margin of an order is: delivery fee − courier cost − payment fee −
Delivery Center vouchers + store plan income + commission. Fixed costs (hub rent, staff,
marketing) are out of scope (A8).

## 2. Goal

Find out whether Delivery Center's orders pay for themselves, and what to change where
they don't. Two questions:

1. **Break-even commission:** what minimum commission makes orders break even, and where
   (city, channel, partner tier, store) is it highest?
2. **Monetization:** where does Delivery Center leave money on the table, and what
   should it change? Each change needs evidence, a size and a forecast of what it would
   have earned.

The result is a proposal of new terms per partner tier (commission, free-delivery
allowance, delivery fee), with a forecast on January to April 2021.

**Source.** Headline orders (finished, closed, amount ≤ 3,382.66) from
`PROD.MARTS.FCT_ORDER_MARGIN` with `dim_store`, `dim_channel` and `dim_date`, as loaded
in the Tableau extract: 351,909 orders, 34.53M BRL of order value (GMV), 1 January to
30 April 2021. The forecast uses the four full months January to April. Definitions and assumptions are in
[data_assumptions.md](data_assumptions.md); data quality in
[profiling/data_issues.md](profiling/data_issues.md).

**How to read the sizes.** We assume stores pay no commission today (A4), so today's
margin is the margin before commission. All sizes assume stores and customers keep behaving as they
do today: they are upper bounds to test in a pilot, not predictions. The data is
fictional and anonymized, and only a partial export, so the results illustrate the method,
not the real company, and the totals are not company totals (F1, F2).

---

## 3. Results

### Break-even commission

Without commission, orders lose **1.16M BRL**: 3.37% of GMV. That is the lowest
commission at which Delivery Center breaks even.

| | Break-even commission |
|---|---|
| All orders | 3.37% |
| Marketplace | 3.22% |
| Own channel | 4.00% |

By week it moves between 2.89% and 3.84% with no clear trend. The loss per order grows
from −3.32 BRL in early January to −4.29 at the end of March, then falls back to −3.1 to
−3.5 in April: bigger baskets in March hold the rate down.

### By city

| City | Share of GMV | Free-delivery share of deliveries | Average order, BRL | Break-even commission |
|---|---|---|---|---|
| **Curitiba** | 6% | 70% | 67.7 | **8.59%** |
| Porto Alegre | 8% | 35% | 82.4 | 4.65% |
| São Paulo | 52% | 37% | 113.6 | 3.07% |
| Rio de Janeiro | 34% | 25% | 89.8 | 2.71% |

Curitiba needs the highest commission: 70% of its deliveries are free (the customer pays
on average 2.30 BRL a delivery against a 7.37 BRL courier) and its baskets are the
smallest, so a percentage of the order value covers less of the courier. The cause is the
same as overall, free delivery, only stronger; it is a small market (6% of GMV).

### Where the 1.16M comes from

| | BRL |
|---|---|
| Free deliveries: courier cost nobody pays | −935K |
| Payment (bank) fees | −738K |
| Delivery Center vouchers | −39K |
| Paid deliveries: fee above courier cost | +470K |
| Store plans | +77K |
| **Uncovered cost** | **−1.16M** |

Free delivery is most of the problem. Paid deliveries already make money.

### By partner tier

Tier on `dim_store`: a store's headline orders divided by the months it had any, counted
from January 2021 (A9). The cuts are fixed numbers, not percentiles, so a store's tier
depends only on its own volume.

| Tier | Average orders a month | About a day | Stores | Share of GMV | Free-delivery share of orders | Break-even commission | Bank fees, % of GMV |
|---|---|---|---|---|---|---|---|
| Gold | 750 or more | 25 or more | 30 | 50% | 14% | 1.13% | 2.58% |
| Silver | 250 to 749 | 8 to 25 | 76 | 26% | 58% | 7.26% | 1.62% |
| Bronze | under 250 | under 8 | 773 | 24% | 46% | 3.94% | 1.76% |

A single break-even rate makes the best partners pay for the others: Gold needs 1.13%,
Silver more than six times that, because of its free deliveries.

## 4. Insights

- **Free delivery, not distance, drives the loss.** Paid deliveries cover the courier up
  to about 6 km, because the fee barely grows with distance (9.2 → 10.5 BRL) while the
  courier costs ~1 BRL more per km. Across all orders, free ones included, delivery
  breaks even only up to about 2 km.
- **A km surcharge from 2 km would be a price rise, not a fix.** Between 2 and 6 km paid
  deliveries already make money; the real loss above 6 km is small.
- **Free deliveries are very uneven.** A typical Silver store on a plan gives ~255 free
  deliveries a month and pays a plan of ~45 BRL. The median Bronze store gives 1 a month
  (75% give fewer than 10). The median Gold store gives 2, but a few give hundreds, up to
  2,174 a month.
- **Growth today is bought with free deliveries.** In March free delivery jumps from 25%
  to 37% of marketplace orders and from 53% to 75% on own channels, together with volume
  (marketplace +42%, own channels ×3.6): it looks like a free-delivery campaign
  (correlation, not proof). Delivery Center pays the courier on each of them, so the loss
  grows with volume: −217K in January, −398K in March, −330K in April. Under the proposal, free
  deliveries above the allowance are paid by the store, so growth stops costing Delivery
  Center.
- **Today's plans cover a fraction of what they promise.** Plans bring 77K against 935K
  of free-delivery cost.
- **Bank fees are not uniform.** Gold pays 2.58% of GMV, the other tiers ~1.7%: the big
  chains' own payment contracts.
- **The order base is concentrated** in a few big Gold stores, so any change to their
  terms is a negotiation, not a price list.

## 5. Recommendation

### Principles

- Gold gets the lowest commission and the largest free-delivery allowance; new stores get
  Gold's commission for their first three months. The top-up price follows each tier's
  delivery cost, not its tier.
- Delivery Center pays for a fixed number of free deliveries per store a month. Above
  that, free delivery is the store's own promotion: the store buys a top-up or the
  customer pays.
- A free delivery never costs the store more than a normal delivery.
- The km charge starts where paid deliveries stop covering the courier (6 km).
- Bank fees stay with Delivery Center for now.

### Terms

| | Gold | Silver | Bronze | New stores, first 3 months |
|---|---|---|---|---|
| Commission on order value | 2% | 3% | 3.5% | 2% |
| Free deliveries on Delivery Center, per store a month | 200 | 50 | 20 | as for their tier |
| Top-up for more free deliveries | R$8.50 each | R$7.00 each | R$8.50 each | as for their tier |
| Delivery fee | as today | no less than the courier cost up to 6 km, +1 BRL per km above 6 km | same as Silver | as for their tier |
| Today's store plans | end | end | end | end |
| Bank fees | Delivery Center | Delivery Center | Delivery Center | Delivery Center |

**Free-delivery allowance:** Gold's 200 and Bronze's 20 cover a typical store of the tier
(75% and 84% of store-months stay within them; the median store gives 2 and 1 free
deliveries a month), while Silver's 50 is set below its typical store (median 222 a
month across all Silver stores, 255 for those on a plan) because Silver's free
deliveries are its loss, so Delivery Center pays for 16% of their cost and the
first step lands near zero.

**Top-up:** packs of +50, +100 or +300 free deliveries (Silver R$350 / R$700 / R$2,100;
Gold and Bronze R$425 / R$850 / R$2,550), prepaid, within 6 km; unused deliveries don't
carry over. Each tier's price sits between the courier cost of these deliveries and the
fee its customers usually pay, so a free delivery never costs the store more than a normal
one: Silver R$7.00 (courier 7.07, usual fee 7.12), Bronze R$8.50 (courier 8.03, usual fee
8.89), Gold R$8.50 (courier 7.62, usual fee 10.58).

Gold pays more per top-up than Silver because its deliveries cost more, but it saves the
most against the usual fee: R$2.08 a delivery (about 20%), against R$0.12 for Silver and
R$0.39 for Bronze. One price for all tiers would break a rule: R$7.00 is below Gold's
courier cost, and R$8.50 is above the fee Silver customers usually pay.

### Rollout

- **First step:** every tier gets its free-delivery allowance (Gold 200, Silver 50,
  Bronze 20) and the top-up; Silver and Bronze get their commission; new stores pay 2% for
  their first three months; plans end. Gold pays no commission yet (0%, as we assume for
  today, A4).
- **Full system:** add Gold's 2%, the minimum delivery fee and the km charge above 6 km.

### Forecast

What January to April 2021 would have earned under these terms, BRL. The interval is a
95% bootstrap over the 879 stores (2,000 draws, same rules, nothing added).

| | Jan | Feb | Mar | Apr | Jan-Apr | 95% interval |
|---|---|---|---|---|---|---|
| Today (no commission) | −217K | −220K | −398K | −330K | −1.16M | −1.41M to −914K |
| First step | −44K | −47K | +46K | +34K | −12K | −151K to +104K |
| Full system | +47K | +44K | +176K | +166K | +433K | +247K to +630K |

The first step brings the margin to about zero. The free-delivery limit does most of the
work, not the commission: Gold's 200 limit alone turns its −197K into −47K (17,666
deliveries above it, +150K in top-ups), so Silver and Bronze can keep a lower rate.

### Risks

The new terms carry real risks. Keeping today's terms is not the safe option, though:
with no commission and no limit on free deliveries, orders lose 3.37% of GMV, Silver
would need a 7.26% commission to break even, and Delivery Center pays for promotions that
stores decide on. These risks are to be managed, not a reason to stay where we are.

- **Silver stores pay much more.** A typical Silver store on a plan gives ~255 free
  deliveries a month and pays ~45 BRL for its plan. Under the new terms it would pay
  about (255 − 50) × 7.00 ≈ 1,435 BRL a month for top-ups. Some Silver stores may leave
  or stop offering free delivery. That is the trade-off of the change: the free
  deliveries they take with them are the ones Delivery Center loses money on today.
  Start with a pilot and individual talks to see which stores stay.
- **Large Gold stores hit the allowance.** The 200 free deliveries a month limit a few
  big Gold stores, who give up to 2,174 a month. Gold brings 50% of GMV and breaks even
  at 1.13% commission, so losing a Gold store costs real margin. Their terms are a
  negotiation, not a price list.
- **Customers may order less.** Where a store stops offering free delivery, some
  customers pay the fee and some stop ordering.

### Limits

What the forecast does not capture.

- Every free delivery above the allowance is assumed to be bought as a top-up (76,726
  Silver and Bronze deliveries, 22% of orders in Jan-Apr, plus 17,666 Gold ones). The risks above, stores that stop offering free delivery and
  customers who stop ordering, are not modelled.
- Unused prepaid top-ups would add margin (about +132K in Jan-Apr if each store bought
  packs of 50 to cover its month); they are not in the forecast.
- Gold at 2% slightly undercovers its own bank fees (2.58% of GMV); Gold's paid
  deliveries make up the difference.
- We assume stores pay no commission today. If some already pay one, today's loss is
  smaller and the gain from the proposal is overstated.
- March and April carry most of the result (volume jump), and there are only four
  months.
- A store's tier is set from its volume over the whole period, later months included
  (A9). A real scheme would use the previous months only.
- Tier review rules (how often, what happens when a store drops below a threshold) are
  still to be defined.
- 1,694 finished orders in the break-even have no payment (all of them: none
  are outliers or outside January to April), yet their delivery fee (7.0K BRL) counts
  as income (G3); treating it as never received raises the 3.37% by 0.02 pp, and
  dropping those orders by less than 0.01 pp.
