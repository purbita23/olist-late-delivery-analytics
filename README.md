# Late Deliveries and Customer Experience Analytics (Olist)

An end-to-end analytics project on about 100K Brazilian e-commerce orders: a MySQL data layer, Python analysis with statistical tests, a chronologically validated machine-learning model that ranks orders by delay risk, and a five-page Power BI dashboard.

**Business question:** Which orders are likely to arrive late, and how much does lateness hurt customer reviews?

**Tools:** MySQL, SQL (CTEs, window functions), Python (pandas, SciPy, scikit-learn, LightGBM, SHAP), Power BI (DAX)

---

## Key results

| Area | Result |
|---|---|
| Scale | 96,470 delivered orders with complete dates; 6.8% arrived late |
| Customer impact | 53.8% of late orders received a 1-star review vs 6.6% of on-time orders (8.1x). Average review 2.27 vs 4.29 (Mann-Whitney U and chi-square, p < 0.001) |
| Severity | Average review falls from 4.19 (on time) to 3.29 (1-3 days late), 2.10 (4-7 days) and 1.70 (8+ days) |
| Timing | Three months (Nov 2017, Feb 2018, Mar 2018) account for about 48% of all late orders |
| Geography | Late rate rises from about 4.5% for orders under 100 km to about 12% beyond 2,000 km; cross-state orders are late 8.1% of the time vs 4.5% for same-state orders |
| Sellers | If above-average sellers (619 sellers with 30+ orders) matched the platform-average late rate, about 18.5% of late orders would be avoided (what-if estimate, not a forecast) |
| Model | LightGBM PR-AUC 0.088 (95% CI 0.079-0.100) vs 0.038 for random guessing. The 10% of orders rated riskiest contain 28.6% of all late orders (2.9x lift) |

---

## Dashboard (Power BI)

The full file is in `dashboard/` (`.pbix` and a PDF export).

| Page | What it shows |
|---|---|
| Overview | KPIs, monthly trend with late % line, late % by state, slicers for month, state and category |
| Why Late | Distance, route type, category, and time spent with seller vs carrier |
| Customer Impact | Review score and 1-star share by days late |
| Seller Actions | Priority list of sellers (30+ orders) ranked by avoidable late orders |
| Risk Model | Late rate, lift and share of late orders by model risk band |

![Overview](dashboard/screenshots/1_overview.png)
![Why Late](dashboard/screenshots/2_why_late.png)
![Customer Impact](dashboard/screenshots/3_customer_impact.png)
![Seller Actions](dashboard/screenshots/4_seller_actions.png)
![Risk Model](dashboard/screenshots/5_risk_model.png)

---

## Approach

### 1. SQL data layer (`sql/olist_sql_pipeline.sql`)
- Health checks: row counts, nulls, duplicates per order, orphan rows, review-comment coverage.
- Clean tables with proper types and primary keys for orders, customers, sellers, products, payments and reviews.
- Items, payments and reviews aggregated to one row per order **before** joining, so no join duplicates rows.
- Geolocation averaged per zip prefix (the raw table has many rows per prefix); seller-to-customer distance computed with the haversine formula.
- Seller history built from orders that were **already delivered before the current order was placed**, so the feature never uses the future.
- Final table `order_features` with one row per delivered order. Columns known only after the order is placed are prefixed `post_` and never used as model features.
- Fifteen business queries (late % by state, route, category, month, distance; seller ranking; Pareto; seller vs carrier time; review impact; what-if).

### 2. Python analysis (`notebooks/01_eda_and_stats.ipynb`)
- Loaded MySQL data with SQLAlchemy and PyMySQL, validated types and missing values.
- Charts for delays by state, month, distance, category, and seller concentration.
- Statistical tests: Mann-Whitney U (review scores, late vs on time), chi-square (1-star share; same-state vs cross-state), Spearman (distance vs delivery days).

### 3. Modelling (`notebooks/02_model_first_run.ipynb`, `notebooks/03_improve_model.ipynb`)
- **Target:** order arrives late (delivery date later than the estimated date).
- **Features:** only information known at order time (promised delivery days, distance, route, state, category, product size and weight, freight, price, payment type, seller history, purchase time).
- **Validation:** chronological split, 65% train / 15% validation / 20% test by purchase time. The test set is the most recent 20% of orders. The winning feature set was chosen on the validation set and reported once on the test set.
- **Models:** logistic regression baseline and LightGBM with class weighting and early stopping.
- **Evaluation:** PR-AUC (late orders are rare), ROC-AUC, bootstrap 95% confidence intervals, and a "flag the riskiest X% of orders" analysis.
- **Explainability:** SHAP values from LightGBM.

### Model results on the test set (late rate 3.8%)

| Model | PR-AUC (95% CI) | ROC-AUC | Late orders caught in riskiest 10% | Precision in riskiest 10% |
|---|---|---|---|---|
| Random guess | 0.038 | 0.500 | 10% | 3.8% |
| Logistic regression | 0.080 (0.072-0.092) | 0.711 | 25.7% | 9.7% |
| **LightGBM (final)** | **0.088 (0.079-0.100)** | **0.720** | **28.6%** | **10.9%** |

Feature-set comparison for LightGBM (test PR-AUC): original features 0.088; without `purchase_month` 0.078; plus route history 0.080; plus seller history 0.076. The confidence intervals of all four overlap, so route and seller history added no measurable gain.

**Risk bands (test set, 17,971 orders)**

| Band | Orders | Late rate | Lift vs average | Share of all late orders |
|---|---|---|---|---|
| High (top 10%) | 1,797 | 10.9% | 2.9x | 28.6% |
| Medium (next 20%) | 3,594 | 5.7% | 1.5x | 30.1% |
| Low (rest) | 12,580 | 2.2% | 0.6x | 41.3% |

**Most influential features (mean absolute SHAP):** purchase month, promised delivery days, customer state, seller's previous late rate, product category, freight, distance.

**How to read these results:** the model ranks orders about 2-3x better than chance, which is useful for deciding where to look first. It is not precise enough to block or cancel orders, and the low-risk band still contains 41% of late orders. The gap between LightGBM and logistic regression is small and their confidence intervals overlap.

---

## Recommendations (hypotheses to test, not proven causes)

1. **Set longer delivery promises** for long-distance and cross-state routes and for peak periods, since promised days, destination state and time of year are the strongest predictors and late rates are highest there.
2. **Review the seller priority list** (`Seller Actions` page): sellers with 30+ orders and an above-average late rate. Matching the platform average could avoid about 18.5% of late orders. A seller's late rate also reflects where their customers are, so review before acting.
3. **Use risk bands to triage proactive customer messages.** The riskiest 30% of orders contain about 59% of late orders.
4. **Monitor the carrier leg.** Late orders spend about 28 days between pickup and delivery vs about 8 for on-time orders, a much larger gap than seller handling time (about 6 vs 3 days).

---

## KPI definitions

| KPI | Definition |
|---|---|
| Late order | `DATE(delivered) > DATE(estimated delivery)` (date level, because the estimate has no time of day) |
| Late % | Late orders / delivered orders |
| Delay days | `DATE(delivered) - DATE(estimated)`; positive means late |
| 1-star % | Orders with a 1-star review / orders with a review |
| Avoidable late orders (seller) | Seller's late orders minus what the platform-average late rate would give on the same number of orders, for sellers above average with 30+ orders |
| Risk band | Test orders ranked by model score: top 10% = High, next 20% = Medium, rest = Low |

---

## Limitations

- **Association, not causation.** Late orders get lower reviews, but damaged or wrong items also lower reviews.
- **Short history.** The data covers about 20 months, so the model cannot separate recurring seasonality from one-off events (Black Friday 2017, the Feb-Mar 2018 delay spike). `purchase_month` improves the score but may not carry over to a new year; without it PR-AUC is 0.078.
- **Changing conditions.** Monthly late rates range from about 1% to 19%, and the test period (late spring to summer 2018) was calm at 3.8%, which makes the scores look lower than they might in a turbulent period.
- **Censoring.** The last weeks of data under-record late orders (still in transit), so the model excludes orders placed from August 2018. The dashboard keeps them.
- **Modest precision.** About 11% of the orders flagged as highest risk were actually late.
- **Promise-setting.** The estimated delivery date is set by the platform, so a late order means a missed promise, not necessarily a slow delivery.
- **Simplifications.** Multi-seller orders use the first item's seller; distance uses zip-prefix centroids; an order placed just before a split date but delivered after it has its outcome used in training (small effect).
- **Single dataset.** Not validated on other marketplaces or years.

---

## Repository structure
Figures 10-13 are from the first model run (notebook 02); final results are in notebook 03.
```
sql/olist_sql_pipeline.sql        MySQL pipeline: checks, clean tables, order_features, analysis queries
notebooks/01_eda_and_stats.ipynb  Load from MySQL, EDA charts, statistical tests
notebooks/02_model_first_run.ipynb  First model run (baseline, LightGBM, SHAP, ablation)
notebooks/03_improve_model.ipynb  Feature-set comparison, final model, logistic regression baseline
notebooks/04_export_for_powerbi.ipynb  Builds the tidy CSV files used by the dashboard
dashboard/                        Power BI file, PDF export and page screenshots
figures/                          Saved charts
docs/one_page_summary.md          One-page summary of problem, findings and advice
```

## How to reproduce

1. Download the dataset from Kaggle: *Brazilian E-Commerce Public Dataset by Olist* (https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce). Check the dataset page for its license and terms. The raw files are not included in this repository.
2. Import the CSV files into MySQL 8 with these table names: `olist_orders_dataset`, `olist_order_items_dataset`, `olist_order_payments_dataset`, `olist_order_reviews_dataset`, `olist_customers_dataset`, `olist_sellers_dataset`, `olist_products_dataset`, `olist_geolocation_dataset`, `product_category_name_translation`.
3. Run `sql/olist_sql_pipeline.sql` part by part.
4. Install the Python packages: `pip install -r requirements.txt`.
5. In notebook 01, edit the connection settings (user, password, host, database name) and run it. Then run notebooks 02, 03 and 04 in order. Notebooks 02 to 04 read `data/order_features.pkl`, which notebook 01 creates.
6. Open `dashboard/olist_delivery_dashboard.pbix` in Power BI Desktop, or view the PDF.

## Author

Purbita Banik 
