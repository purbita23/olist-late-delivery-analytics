/* =====================================================================
   OLIST LATE-DELIVERY PROJECT : COMPLETE SQL PIPELINE (MySQL 8.0+)
   ---------------------------------------------------------------------
   Parts
     0. Setup and column-type check
     1. Data health checks
     2. Build clean tables (one row per order after aggregation)
     3. Build the final one-row-per-order table: order_features
     4. Data quality log
     5. Business analysis queries (for findings and the dashboard)
     6. Export queries for Python

   Run it part by part in PopSQL (select a statement, then run it).
   Table names assume the default Kaggle CSV names:
     olist_orders_dataset, olist_order_items_dataset,
     olist_order_payments_dataset, olist_order_reviews_dataset,
     olist_customers_dataset, olist_sellers_dataset,
     olist_products_dataset, olist_geolocation_dataset,
     product_category_name_translation

   KPI DEFINITION USED EVERYWHERE
     is_late    = 1 if DATE(delivered) > DATE(estimated delivery)
     delay_days = DATE(delivered) - DATE(estimated); positive = late
   (The estimate has no time of day, so the comparison is at date level.
    Numbers can differ slightly from earlier queries that compared
    full timestamps.)

   COLUMN NAMING RULE (prevents data leakage in ML)
     post_*  = only known AFTER the order was placed. Use for analysis,
               never as model features.
     is_late, delay_days, delivery_days = targets / outcomes.
   ===================================================================== */


/* =====================================================================
   PART 0. SETUP
   ===================================================================== */

-- USE olist;   -- put your database name here if needed

-- Check the column types. If the date columns show text/varchar, that is
-- fine: the script below converts them safely either way.
DESCRIBE olist_orders_dataset;
DESCRIBE olist_geolocation_dataset;


/* =====================================================================
   PART 1. DATA HEALTH CHECKS
   ===================================================================== */

-- 1.1 Row count of every table
SELECT 'orders'      AS tbl, COUNT(*) AS n FROM olist_orders_dataset
UNION ALL SELECT 'items',       COUNT(*) FROM olist_order_items_dataset
UNION ALL SELECT 'payments',    COUNT(*) FROM olist_order_payments_dataset
UNION ALL SELECT 'reviews',     COUNT(*) FROM olist_order_reviews_dataset
UNION ALL SELECT 'customers',   COUNT(*) FROM olist_customers_dataset
UNION ALL SELECT 'sellers',     COUNT(*) FROM olist_sellers_dataset
UNION ALL SELECT 'products',    COUNT(*) FROM olist_products_dataset
UNION ALL SELECT 'geolocation', COUNT(*) FROM olist_geolocation_dataset;

-- 1.2 Order status split
SELECT order_status,
       COUNT(*) AS orders,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM olist_orders_dataset
GROUP BY order_status
ORDER BY orders DESC;

-- 1.3 Null / blank counts in the date columns
SELECT
    COUNT(*) AS total_orders,
    SUM(order_purchase_timestamp      IS NULL OR order_purchase_timestamp      = '') AS null_purchase,
    SUM(order_approved_at             IS NULL OR order_approved_at             = '') AS null_approved,
    SUM(order_delivered_carrier_date  IS NULL OR order_delivered_carrier_date  = '') AS null_carrier,
    SUM(order_delivered_customer_date IS NULL OR order_delivered_customer_date = '') AS null_delivered,
    SUM(order_estimated_delivery_date IS NULL OR order_estimated_delivery_date = '') AS null_estimated
FROM olist_orders_dataset;

-- 1.4 Missing delivery dates by status (most should be non-delivered)
SELECT order_status,
       COUNT(*) AS orders,
       SUM(order_delivered_customer_date IS NULL OR order_delivered_customer_date = '') AS missing_delivery_date
FROM olist_orders_dataset
GROUP BY order_status
ORDER BY orders DESC;

-- 1.5 Rows per order in items / payments / reviews
SELECT 'items' AS tbl, rows_per_order, COUNT(*) AS orders
FROM (SELECT order_id, COUNT(*) AS rows_per_order
      FROM olist_order_items_dataset GROUP BY order_id) t
GROUP BY rows_per_order
ORDER BY rows_per_order;

SELECT 'payments' AS tbl, rows_per_order, COUNT(*) AS orders
FROM (SELECT order_id, COUNT(*) AS rows_per_order
      FROM olist_order_payments_dataset GROUP BY order_id) t
GROUP BY rows_per_order
ORDER BY rows_per_order;

SELECT 'reviews' AS tbl, rows_per_order, COUNT(*) AS orders
FROM (SELECT order_id, COUNT(*) AS rows_per_order
      FROM olist_order_reviews_dataset GROUP BY order_id) t
GROUP BY rows_per_order
ORDER BY rows_per_order;

-- 1.6 Orphan checks (rows that fail to join)
SELECT COUNT(*) AS items_without_order
FROM olist_order_items_dataset i
LEFT JOIN olist_orders_dataset o ON o.order_id = i.order_id
WHERE o.order_id IS NULL;

SELECT COUNT(*) AS orders_without_items
FROM olist_orders_dataset o
LEFT JOIN olist_order_items_dataset i ON i.order_id = o.order_id
WHERE i.order_id IS NULL;

-- 1.7 Duplicated keys in dimension tables (each should return 0 rows)
SELECT customer_id, COUNT(*) FROM olist_customers_dataset GROUP BY customer_id HAVING COUNT(*) > 1;
SELECT seller_id,   COUNT(*) FROM olist_sellers_dataset   GROUP BY seller_id   HAVING COUNT(*) > 1;
SELECT product_id,  COUNT(*) FROM olist_products_dataset  GROUP BY product_id  HAVING COUNT(*) > 1;

-- 1.8 How many reviews have comment text? (decides if the NLP add-on is worth it)
SELECT COUNT(*) AS total_reviews,
       SUM(NULLIF(CAST(review_comment_message AS CHAR), '') IS NOT NULL) AS with_comment,
       ROUND(100 * AVG(NULLIF(CAST(review_comment_message AS CHAR), '') IS NOT NULL), 2) AS pct_with_comment
FROM olist_order_reviews_dataset;


/* =====================================================================
   PART 2. BUILD CLEAN TABLES
   Every table below ends up with ONE ROW per key, with proper types and
   a primary key, so later joins cannot duplicate rows.
   ===================================================================== */

-- 2.1 Orders with real DATETIME columns
DROP TABLE IF EXISTS orders_clean;
CREATE TABLE orders_clean (
    order_id     VARCHAR(32) PRIMARY KEY,
    customer_id  VARCHAR(32),
    order_status VARCHAR(20),
    purchase_ts  DATETIME,
    approved_ts  DATETIME,
    carrier_ts   DATETIME,
    delivered_ts DATETIME,
    estimated_ts DATETIME,
    INDEX idx_customer (customer_id)
);

INSERT INTO orders_clean
SELECT order_id,
       customer_id,
       order_status,
       STR_TO_DATE(NULLIF(CAST(order_purchase_timestamp      AS CHAR), ''), '%Y-%m-%d %H:%i:%s'),
       STR_TO_DATE(NULLIF(CAST(order_approved_at             AS CHAR), ''), '%Y-%m-%d %H:%i:%s'),
       STR_TO_DATE(NULLIF(CAST(order_delivered_carrier_date  AS CHAR), ''), '%Y-%m-%d %H:%i:%s'),
       STR_TO_DATE(NULLIF(CAST(order_delivered_customer_date AS CHAR), ''), '%Y-%m-%d %H:%i:%s'),
       STR_TO_DATE(NULLIF(CAST(order_estimated_delivery_date AS CHAR), ''), '%Y-%m-%d %H:%i:%s')
FROM olist_orders_dataset;

-- 2.2 Customers
DROP TABLE IF EXISTS customers_clean;
CREATE TABLE customers_clean (
    customer_id        VARCHAR(32) PRIMARY KEY,
    customer_unique_id VARCHAR(32),
    zip                INT,
    city               VARCHAR(60),
    state              CHAR(2)
);

INSERT INTO customers_clean
SELECT customer_id,
       customer_unique_id,
       CAST(customer_zip_code_prefix AS UNSIGNED),
       customer_city,
       customer_state
FROM olist_customers_dataset;

-- 2.3 Sellers
DROP TABLE IF EXISTS sellers_clean;
CREATE TABLE sellers_clean (
    seller_id VARCHAR(32) PRIMARY KEY,
    zip       INT,
    city      VARCHAR(60),
    state     CHAR(2)
);

INSERT INTO sellers_clean
SELECT seller_id,
       CAST(seller_zip_code_prefix AS UNSIGNED),
       seller_city,
       seller_state
FROM olist_sellers_dataset;

-- 2.4 Products (English category, weight, volume)
DROP TABLE IF EXISTS products_clean;
CREATE TABLE products_clean (
    product_id  VARCHAR(32) PRIMARY KEY,
    category_en VARCHAR(80),
    weight_g    DECIMAL(12,2),
    volume_cm3  DECIMAL(14,2)
);

INSERT INTO products_clean
SELECT p.product_id,
       COALESCE(t.product_category_name_english,
                NULLIF(CAST(p.product_category_name AS CHAR), ''),
                'unknown'),
       CAST(NULLIF(CAST(p.product_weight_g AS CHAR), '') AS DECIMAL(12,2)),
       CAST(NULLIF(CAST(p.product_length_cm AS CHAR), '') AS DECIMAL(12,2))
     * CAST(NULLIF(CAST(p.product_height_cm AS CHAR), '') AS DECIMAL(12,2))
     * CAST(NULLIF(CAST(p.product_width_cm  AS CHAR), '') AS DECIMAL(12,2))
FROM olist_products_dataset p
LEFT JOIN product_category_name_translation t
       ON t.product_category_name = p.product_category_name;

-- 2.5 Geolocation: the raw table has MANY rows per zip prefix.
--     Average lat/lng per prefix so joins give exactly one row.
DROP TABLE IF EXISTS geo_zip;
CREATE TABLE geo_zip (
    zip INT PRIMARY KEY,
    lat DOUBLE,
    lng DOUBLE
);

INSERT INTO geo_zip
SELECT CAST(geolocation_zip_code_prefix AS UNSIGNED) AS zip,
       AVG(CAST(geolocation_lat AS DECIMAL(18,14))),
       AVG(CAST(geolocation_lng AS DECIMAL(18,14)))
FROM olist_geolocation_dataset
GROUP BY CAST(geolocation_zip_code_prefix AS UNSIGNED);

-- 2.6 Items aggregated to one row per order.
--     "main seller" and "main category" come from the first item of the order.
DROP TABLE IF EXISTS items_agg;
CREATE TABLE items_agg (
    order_id          VARCHAR(32) PRIMARY KEY,
    main_seller_id    VARCHAR(32),
    main_category     VARCHAR(80),
    n_items           INT,
    n_sellers         INT,
    n_products        INT,
    total_price       DECIMAL(12,2),
    total_freight     DECIMAL(12,2),
    total_weight_g    DECIMAL(14,2),
    total_volume_cm3  DECIMAL(16,2),
    shipping_limit_ts DATETIME
);

INSERT INTO items_agg
SELECT order_id,
       MAX(CASE WHEN rn = 1 THEN seller_id   END),
       MAX(CASE WHEN rn = 1 THEN category_en END),
       COUNT(*),
       COUNT(DISTINCT seller_id),
       COUNT(DISTINCT product_id),
       SUM(price),
       SUM(freight),
       SUM(weight_g),
       SUM(volume_cm3),
       MAX(shipping_limit_ts)
FROM (
    SELECT i.order_id,
           i.product_id,
           i.seller_id,
           CAST(i.price         AS DECIMAL(12,2)) AS price,
           CAST(i.freight_value AS DECIMAL(12,2)) AS freight,
           STR_TO_DATE(NULLIF(CAST(i.shipping_limit_date AS CHAR), ''), '%Y-%m-%d %H:%i:%s') AS shipping_limit_ts,
           p.category_en,
           p.weight_g,
           p.volume_cm3,
           ROW_NUMBER() OVER (PARTITION BY i.order_id
                              ORDER BY CAST(i.order_item_id AS UNSIGNED)) AS rn
    FROM olist_order_items_dataset i
    LEFT JOIN products_clean p ON p.product_id = i.product_id
) x
GROUP BY order_id;

-- 2.7 Payments aggregated to one row per order
DROP TABLE IF EXISTS payments_agg;
CREATE TABLE payments_agg (
    order_id          VARCHAR(32) PRIMARY KEY,
    main_payment_type VARCHAR(30),
    n_payment_rows    INT,
    max_installments  INT,
    total_payment     DECIMAL(12,2)
);

INSERT INTO payments_agg
SELECT order_id,
       MAX(CASE WHEN rn = 1 THEN payment_type END),
       COUNT(*),
       MAX(installments),
       SUM(pay_value)
FROM (
    SELECT order_id,
           payment_type,
           CAST(payment_installments AS UNSIGNED) AS installments,
           CAST(payment_value AS DECIMAL(12,2))   AS pay_value,
           ROW_NUMBER() OVER (PARTITION BY order_id
                              ORDER BY CAST(payment_sequential AS UNSIGNED)) AS rn
    FROM olist_order_payments_dataset
) x
GROUP BY order_id;

-- 2.8 Reviews: keep the LATEST review per order (a few orders have several)
DROP TABLE IF EXISTS reviews_agg;
CREATE TABLE reviews_agg (
    order_id          VARCHAR(32) PRIMARY KEY,
    n_reviews         INT,
    review_score      TINYINT,
    review_created_ts DATETIME,
    review_comment    TEXT
);

INSERT INTO reviews_agg
SELECT order_id, n_reviews, review_score, review_created_ts, review_comment
FROM (
    SELECT order_id,
           COUNT(*) OVER (PARTITION BY order_id) AS n_reviews,
           CAST(review_score AS UNSIGNED)        AS review_score,
           STR_TO_DATE(NULLIF(CAST(review_creation_date AS CHAR), ''), '%Y-%m-%d %H:%i:%s') AS review_created_ts,
           NULLIF(CAST(review_comment_message AS CHAR), '') AS review_comment,
           ROW_NUMBER() OVER (
               PARTITION BY order_id
               ORDER BY STR_TO_DATE(NULLIF(CAST(review_creation_date  AS CHAR), ''), '%Y-%m-%d %H:%i:%s') DESC,
                        STR_TO_DATE(NULLIF(CAST(review_answer_timestamp AS CHAR), ''), '%Y-%m-%d %H:%i:%s') DESC
           ) AS rn
    FROM olist_order_reviews_dataset
) x
WHERE rn = 1;

-- 2.9 Delivered orders with their seller and outcome (helper for seller history)
DROP TABLE IF EXISTS delivered_base;
CREATE TABLE delivered_base (
    order_id     VARCHAR(32) PRIMARY KEY,
    seller_id    VARCHAR(32),
    purchase_ts  DATETIME,
    delivered_ts DATETIME,
    is_late      TINYINT,
    INDEX idx_seller_delivered (seller_id, delivered_ts)
);

INSERT INTO delivered_base
SELECT o.order_id,
       ia.main_seller_id,
       o.purchase_ts,
       o.delivered_ts,
       (DATE(o.delivered_ts) > DATE(o.estimated_ts))
FROM orders_clean o
JOIN items_agg ia ON ia.order_id = o.order_id
WHERE o.order_status = 'delivered'
  AND o.delivered_ts IS NOT NULL
  AND o.estimated_ts IS NOT NULL;

-- 2.10 Leak-free seller history.
--      For each order: how many of the seller's earlier orders had ALREADY
--      been delivered before this order was placed, and how many were late.
--      (This may take a minute or two.)
DROP TABLE IF EXISTS seller_history;
CREATE TABLE seller_history (
    order_id           VARCHAR(32) PRIMARY KEY,
    seller_prev_orders INT,
    seller_prev_late   INT
);

INSERT INTO seller_history
SELECT a.order_id,
       COUNT(b.order_id),
       COALESCE(SUM(b.is_late), 0)
FROM delivered_base a
LEFT JOIN delivered_base b
       ON b.seller_id    = a.seller_id
      AND b.delivered_ts < a.purchase_ts
GROUP BY a.order_id;


/* =====================================================================
   PART 3. FINAL TABLE: ONE ROW PER DELIVERED ORDER
   ===================================================================== */

DROP TABLE IF EXISTS order_features;
CREATE TABLE order_features AS
SELECT
    /* ---- keys ---- */
    o.order_id,
    o.customer_id,
    c.customer_unique_id,
    ia.main_seller_id                                         AS seller_id,

    /* ---- time of purchase (known at order time) ---- */
    o.purchase_ts,
    YEAR(o.purchase_ts)                                       AS purchase_year,
    MONTH(o.purchase_ts)                                      AS purchase_month,
    DAYOFWEEK(o.purchase_ts)                                  AS purchase_dow,      -- 1 = Sunday
    HOUR(o.purchase_ts)                                       AS purchase_hour,

    /* ---- outcomes / targets (NOT features) ---- */
    o.delivered_ts,
    o.estimated_ts,
    (DATE(o.delivered_ts) > DATE(o.estimated_ts))             AS is_late,
    DATEDIFF(DATE(o.delivered_ts), DATE(o.estimated_ts))      AS delay_days,        -- positive = late
    ROUND(TIMESTAMPDIFF(SECOND, o.purchase_ts, o.delivered_ts) / 86400, 2) AS delivery_days,

    /* ---- features known at order time ---- */
    ROUND(TIMESTAMPDIFF(SECOND, o.purchase_ts, o.estimated_ts) / 86400, 2) AS estimated_days,
    ROUND(TIMESTAMPDIFF(SECOND, o.purchase_ts, ia.shipping_limit_ts) / 86400, 2) AS shipping_limit_days,
    c.state                                                   AS customer_state,
    c.city                                                    AS customer_city,
    s.state                                                   AS seller_state,
    s.city                                                    AS seller_city,
    (c.state = s.state)                                       AS same_state,
    ROUND(
        2 * 6371 * ASIN(SQRT(
            POW(SIN(RADIANS(gc.lat - gs.lat) / 2), 2) +
            COS(RADIANS(gs.lat)) * COS(RADIANS(gc.lat)) *
            POW(SIN(RADIANS(gc.lng - gs.lng) / 2), 2)
        )), 1)                                                AS distance_km,       -- haversine
    ia.main_category                                          AS category,
    ia.n_items,
    ia.n_sellers,
    ia.n_products,
    ia.total_price,
    ia.total_freight,
    ROUND(ia.total_freight / NULLIF(ia.total_price, 0), 3)    AS freight_ratio,
    ia.total_weight_g,
    ia.total_volume_cm3,
    pa.main_payment_type,
    pa.max_installments,
    sh.seller_prev_orders,
    ROUND(sh.seller_prev_late / NULLIF(sh.seller_prev_orders, 0), 4) AS seller_prev_late_rate,

    /* ---- post-order columns: ANALYSIS ONLY, never model features ---- */
    ROUND(TIMESTAMPDIFF(SECOND, o.purchase_ts, o.approved_ts) / 3600, 2)    AS post_approval_hours,
    ROUND(TIMESTAMPDIFF(SECOND, o.purchase_ts, o.carrier_ts) / 86400, 2)    AS post_seller_handling_days,
    ROUND(TIMESTAMPDIFF(SECOND, o.carrier_ts, o.delivered_ts) / 86400, 2)   AS post_carrier_days,
    ra.review_score                                           AS post_review_score,
    (ra.review_comment IS NOT NULL)                           AS post_has_review_comment
FROM orders_clean o
JOIN items_agg        ia ON ia.order_id    = o.order_id
JOIN customers_clean  c  ON c.customer_id  = o.customer_id
LEFT JOIN sellers_clean   s  ON s.seller_id    = ia.main_seller_id
LEFT JOIN geo_zip         gc ON gc.zip         = c.zip
LEFT JOIN geo_zip         gs ON gs.zip         = s.zip
LEFT JOIN payments_agg    pa ON pa.order_id    = o.order_id
LEFT JOIN reviews_agg     ra ON ra.order_id    = o.order_id
LEFT JOIN seller_history  sh ON sh.order_id    = o.order_id
WHERE o.order_status = 'delivered'
  AND o.delivered_ts IS NOT NULL
  AND o.estimated_ts IS NOT NULL;

ALTER TABLE order_features ADD PRIMARY KEY (order_id);
CREATE INDEX idx_of_seller ON order_features (seller_id);
CREATE INDEX idx_of_cstate ON order_features (customer_state);
CREATE INDEX idx_of_purch  ON order_features (purchase_ts);

-- Sanity check: the row count must equal the number of delivered orders
-- with dates, and the primary key above guarantees no duplicates.
SELECT COUNT(*)                          AS rows_in_table,
       COUNT(DISTINCT order_id)          AS distinct_orders,
       ROUND(100 * AVG(is_late), 2)      AS late_pct
FROM order_features;


/* =====================================================================
   PART 4. DATA QUALITY LOG (put these numbers in your README)
   ===================================================================== */

SELECT 'Total orders in raw table'                         AS item, COUNT(*) AS n FROM orders_clean
UNION ALL SELECT 'Delivered orders',                       COUNT(*) FROM orders_clean WHERE order_status = 'delivered'
UNION ALL SELECT 'Delivered but missing delivery date (excluded)', COUNT(*)
          FROM orders_clean WHERE order_status = 'delivered' AND delivered_ts IS NULL
UNION ALL SELECT 'Orders with no items (excluded)',        COUNT(*)
          FROM orders_clean o LEFT JOIN items_agg ia ON ia.order_id = o.order_id
          WHERE ia.order_id IS NULL
UNION ALL SELECT 'Rows in final order_features table',     COUNT(*) FROM order_features
UNION ALL SELECT 'Missing distance (no geolocation match)', COUNT(*) FROM order_features WHERE distance_km IS NULL
UNION ALL SELECT 'Missing product weight',                 COUNT(*) FROM order_features WHERE total_weight_g IS NULL
UNION ALL SELECT 'Missing review score',                   COUNT(*) FROM order_features WHERE post_review_score IS NULL
UNION ALL SELECT 'Orders with more than one seller',       COUNT(*) FROM order_features WHERE n_sellers > 1
UNION ALL SELECT 'Delivered before approval (odd dates)',  COUNT(*) FROM order_features WHERE post_approval_hours < 0
UNION ALL SELECT 'Orders with no seller history yet',      COUNT(*) FROM order_features WHERE seller_prev_orders = 0;


/* =====================================================================
   PART 5. BUSINESS ANALYSIS QUERIES
   All run on order_features. Save each result as a chart or finding.
   ===================================================================== */

-- 5.1 Overall delivery KPIs
SELECT COUNT(*)                                          AS delivered_orders,
       SUM(is_late)                                      AS late_orders,
       ROUND(100 * AVG(is_late), 2)                      AS late_pct,
       ROUND(100 * (1 - AVG(is_late)), 2)                AS on_time_pct,
       ROUND(AVG(delivery_days), 1)                      AS avg_delivery_days,
       ROUND(AVG(estimated_days), 1)                     AS avg_estimated_days,
       ROUND(AVG(CASE WHEN is_late = 1 THEN delay_days END), 1) AS avg_days_late_when_late
FROM order_features;

-- 5.2 Late % by customer state
SELECT customer_state,
       COUNT(*)                         AS orders,
       SUM(is_late)                     AS late_orders,
       ROUND(100 * AVG(is_late), 2)     AS late_pct,
       ROUND(AVG(delivery_days), 1)     AS avg_delivery_days
FROM order_features
GROUP BY customer_state
ORDER BY late_pct DESC;

-- 5.3 Late % by seller state
SELECT seller_state,
       COUNT(*)                         AS orders,
       ROUND(100 * AVG(is_late), 2)     AS late_pct
FROM order_features
GROUP BY seller_state
HAVING orders >= 100
ORDER BY late_pct DESC;

-- 5.4 Same-state vs cross-state orders
SELECT CASE WHEN same_state = 1 THEN 'Same state' ELSE 'Cross state' END AS route_type,
       COUNT(*)                         AS orders,
       ROUND(100 * AVG(is_late), 2)     AS late_pct,
       ROUND(AVG(delivery_days), 1)     AS avg_delivery_days,
       ROUND(AVG(distance_km), 0)       AS avg_distance_km
FROM order_features
GROUP BY route_type;

-- 5.5 Worst seller-state -> customer-state routes (min 100 orders)
SELECT seller_state, customer_state,
       COUNT(*)                         AS orders,
       SUM(is_late)                     AS late_orders,
       ROUND(100 * AVG(is_late), 2)     AS late_pct,
       ROUND(AVG(distance_km), 0)       AS avg_distance_km
FROM order_features
GROUP BY seller_state, customer_state
HAVING orders >= 100
ORDER BY late_pct DESC
LIMIT 20;

-- 5.6 Late % by product category (min 100 orders)
SELECT category,
       COUNT(*)                         AS orders,
       SUM(is_late)                     AS late_orders,
       ROUND(100 * AVG(is_late), 2)     AS late_pct
FROM order_features
GROUP BY category
HAVING orders >= 100
ORDER BY late_pct DESC;

-- 5.7 Monthly trend (small 2016 months have few orders; filter if they distract)
SELECT DATE_FORMAT(purchase_ts, '%Y-%m')  AS purchase_month,
       COUNT(*)                           AS orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct,
       ROUND(AVG(delivery_days), 1)       AS avg_delivery_days
FROM order_features
GROUP BY purchase_month
ORDER BY purchase_month;

-- 5.8 Late % by order size, freight and weight buckets
SELECT CASE WHEN n_items = 1 THEN '1 item'
            WHEN n_items = 2 THEN '2 items'
            ELSE '3+ items' END           AS item_bucket,
       COUNT(*)                           AS orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct
FROM order_features
GROUP BY item_bucket
ORDER BY MIN(n_items);

SELECT CASE WHEN total_freight < 15 THEN '1. Under 15'
            WHEN total_freight < 25 THEN '2. 15-25'
            WHEN total_freight < 40 THEN '3. 25-40'
            ELSE '4. 40+' END             AS freight_bucket,
       COUNT(*)                           AS orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct
FROM order_features
GROUP BY freight_bucket
ORDER BY freight_bucket;

SELECT CASE WHEN total_weight_g IS NULL    THEN '0. Unknown'
            WHEN total_weight_g < 500      THEN '1. Under 0.5 kg'
            WHEN total_weight_g < 2000     THEN '2. 0.5-2 kg'
            WHEN total_weight_g < 5000     THEN '3. 2-5 kg'
            ELSE '4. 5 kg+' END           AS weight_bucket,
       COUNT(*)                           AS orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct
FROM order_features
GROUP BY weight_bucket
ORDER BY weight_bucket;

-- 5.9 Late % by distance bucket
SELECT CASE WHEN distance_km IS NULL THEN '0. Unknown'
            WHEN distance_km < 100   THEN '1. Under 100 km'
            WHEN distance_km < 500   THEN '2. 100-500 km'
            WHEN distance_km < 1000  THEN '3. 500-1000 km'
            WHEN distance_km < 2000  THEN '4. 1000-2000 km'
            ELSE '5. 2000+ km' END        AS distance_bucket,
       COUNT(*)                           AS orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct
FROM order_features
GROUP BY distance_bucket
ORDER BY distance_bucket;

-- 5.10 Seller ranking by late %, min 30 orders
SELECT seller_id,
       seller_state,
       COUNT(*)                           AS orders,
       SUM(is_late)                       AS late_orders,
       ROUND(100 * AVG(is_late), 2)       AS late_pct,
       ROUND(AVG(post_review_score), 2)   AS avg_review
FROM order_features
GROUP BY seller_id, seller_state
HAVING orders >= 30
ORDER BY late_pct DESC;

-- 5.11 Pareto: what share of all late orders comes from the worst sellers?
WITH s AS (
    SELECT seller_id, COUNT(*) AS orders, SUM(is_late) AS late_orders
    FROM order_features
    GROUP BY seller_id
),
r AS (
    SELECT s.*,
           SUM(late_orders) OVER (ORDER BY late_orders DESC, seller_id) AS cum_late,
           ROW_NUMBER()     OVER (ORDER BY late_orders DESC, seller_id) AS rnk,
           COUNT(*)         OVER ()                                     AS n_sellers
    FROM s
)
SELECT rnk,
       seller_id,
       orders,
       late_orders,
       ROUND(100 * late_orders / orders, 2)                       AS late_pct,
       ROUND(100 * rnk / n_sellers, 2)                            AS pct_of_sellers,
       ROUND(100 * cum_late / (SELECT SUM(late_orders) FROM s), 2) AS cum_pct_of_all_late_orders
FROM r
ORDER BY rnk;

-- 5.12 Where is the time lost: seller handling or carrier?
SELECT CASE WHEN is_late = 1 THEN 'Late' ELSE 'On time' END       AS delivery_status,
       COUNT(*)                                                    AS orders,
       ROUND(AVG(post_seller_handling_days), 1)                    AS avg_seller_handling_days,
       ROUND(AVG(post_carrier_days), 1)                            AS avg_carrier_days
FROM order_features
WHERE post_seller_handling_days IS NOT NULL
  AND post_carrier_days IS NOT NULL
GROUP BY delivery_status;

-- 5.13 Review score: late vs on-time
SELECT CASE WHEN is_late = 1 THEN 'Late' ELSE 'On time' END       AS delivery_status,
       COUNT(*)                                                    AS orders,
       ROUND(AVG(post_review_score), 2)                            AS avg_review_score,
       ROUND(100 * AVG(post_review_score = 1), 2)                  AS pct_1_star,
       ROUND(100 * AVG(post_review_score >= 4), 2)                 AS pct_4_or_5_star
FROM order_features
WHERE post_review_score IS NOT NULL
GROUP BY delivery_status;

-- 5.14 Review score by how many days late
SELECT CASE WHEN delay_days <= -8 THEN '1. 8+ days early'
            WHEN delay_days <= 0  THEN '2. On time (0-7 days early)'
            WHEN delay_days <= 3  THEN '3. 1-3 days late'
            WHEN delay_days <= 7  THEN '4. 4-7 days late'
            ELSE '5. 8+ days late' END                             AS delay_bucket,
       COUNT(*)                                                    AS orders,
       ROUND(AVG(post_review_score), 2)                            AS avg_review_score,
       ROUND(100 * AVG(post_review_score = 1), 2)                  AS pct_1_star
FROM order_features
WHERE post_review_score IS NOT NULL
GROUP BY delay_bucket
ORDER BY delay_bucket;

-- 5.15 Business what-if: if every seller (min 30 orders) with a late rate
--      above the platform average performed AT the average, how many fewer
--      late orders would there be?
WITH overall AS (
    SELECT AVG(is_late) AS rate, SUM(is_late) AS total_late
    FROM order_features
),
s AS (
    SELECT seller_id, COUNT(*) AS orders, SUM(is_late) AS late_orders
    FROM order_features
    GROUP BY seller_id
    HAVING COUNT(*) >= 30
)
SELECT COUNT(*)                                                    AS sellers_above_average,
       ROUND(SUM(s.late_orders - s.orders * o.rate), 0)            AS late_orders_avoided,
       MAX(o.total_late)                                           AS total_late_orders,
       ROUND(100 * SUM(s.late_orders - s.orders * o.rate) / MAX(o.total_late), 2) AS pct_reduction_in_late_orders
FROM s
CROSS JOIN overall o
WHERE s.late_orders > s.orders * o.rate;


/* =====================================================================
   PART 6. EXPORT FOR PYTHON
   In Python:  df = pd.read_sql("SELECT * FROM order_features", engine)
   Keep the post_* columns out of the model features.
   ===================================================================== */

SELECT * FROM order_features;
