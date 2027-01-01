# One-Page Summary: Late Deliveries and Customer Experience (Olist)

## Problem
An online marketplace promises a delivery date. When orders arrive after it, customers are unhappy. Which orders are likely to be late, how much does lateness hurt reviews, and where should the business act first?

## Data
Olist Brazilian e-commerce dataset (Kaggle): orders, items, payments, reviews, customers, sellers, products and geolocation. After cleaning, 96,470 delivered orders with complete dates remained. The late rate is 6.8%, where late means delivered after the estimated date.

## What I did
1. Built a MySQL pipeline: data checks, clean tables, one row per order, distance between seller and customer, and seller history that uses only orders already delivered.
2. Analysed delays in Python and tested the review impact statistically.
3. Trained logistic regression and LightGBM to predict lateness at order time, validated chronologically (train on older orders, test on the most recent 20%).
4. Built a five-page Power BI dashboard: overview, causes, customer impact, seller action list, model risk bands.

## Findings
- **Lateness hurts reviews badly.** 53.8% of late orders get 1 star vs 6.6% of on-time orders (8.1x). Average review: 2.27 vs 4.29. Even 1-3 days late cuts the average to 3.29.
- **Delays are concentrated in time.** Nov 2017, Feb 2018 and Mar 2018 hold about 48% of all late orders.
- **Distance and routes matter.** Late rate rises from about 4.5% (under 100 km) to about 12% (over 2,000 km). Cross-state orders are late 8.1% of the time vs 4.5% for same-state.
- **The carrier leg dominates.** Late orders spend about 28 days in transit vs about 8 for on-time orders. Seller handling time differs much less (about 6 vs 3 days).
- **Sellers:** if above-average sellers (619 with 30+ orders) matched the platform average late rate, about 18.5% of late orders would be avoided.
- **Model:** LightGBM PR-AUC 0.088 (95% CI 0.079-0.100) vs 0.038 for random guessing; logistic regression scored 0.080. The riskiest 10% of orders contain 28.6% of all late orders (2.9x lift).

## Advice
1. Lengthen delivery promises for long-distance and cross-state routes and for peak periods.
2. Review the priority seller list (ranked by avoidable late orders) before taking action, since a seller's late rate also reflects where their customers are.
3. Use the risk bands to send proactive updates to high-risk orders. The riskiest 30% contain about 59% of late orders.
4. Track carrier performance on long routes more closely than seller handling time.

## Limits
Results show association, not proof of cause. Only 20 months of data, with strong one-off events, so the month effect may not repeat. The model ranks risk well enough to prioritise checks, but it is not precise enough to block orders (about 11% of the riskiest orders were actually late, and the low-risk band still holds 41% of late orders).
