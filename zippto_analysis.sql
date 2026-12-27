-- 0. Load raw files
CREATE OR REPLACE TABLE raw AS SELECT * FROM read_csv('orders.csv', all_varchar=true);

-- 1. Fix timestamps (UTC -> IST) and city spellings
CREATE OR REPLACE TABLE std AS
SELECT order_id, customer_id, store_id, rider_id,
  CASE lower(trim(city))
    WHEN 'bengaluru' THEN 'Bengaluru' WHEN 'bangalore' THEN 'Bengaluru' WHEN 'blr' THEN 'Bengaluru'
    WHEN 'mumbai' THEN 'Mumbai' WHEN 'bombay' THEN 'Mumbai'
    WHEN 'gurugram' THEN 'Gurugram' WHEN 'gurgaon' THEN 'Gurugram'
    WHEN 'hyderabad' THEN 'Hyderabad' WHEN 'hyd' THEN 'Hyderabad' END AS city,
  CASE WHEN created_at LIKE '%Z'
       THEN strptime(created_at,'%Y-%m-%dT%H:%M:%SZ') + INTERVAL '330 minutes'
       ELSE strptime(created_at,'%Y-%m-%d %H:%M:%S') END AS ts,
  status, gmv::DOUBLE AS gmv, discount::DOUBLE AS discount, delivery_fee::DOUBLE AS fee,
  promised_minutes::DOUBLE AS promised, delivered_minutes::DOUBLE AS delivered,
  is_test::BOOLEAN AS is_test
FROM raw;

-- 2. Remove duplicates (one row per order_id + status) and test orders
CREATE OR REPLACE TABLE dedup AS
SELECT * FROM std QUALIFY row_number() OVER (PARTITION BY order_id, status ORDER BY ts) = 1;
CREATE OR REPLACE TABLE clean AS SELECT * FROM dedup WHERE NOT is_test;

-- 3. Delivered orders with their refunds
CREATE OR REPLACE TABLE o AS
WITH ref AS (SELECT regexp_replace(order_id,'-R$','') AS order_id, -sum(gmv) AS refund
             FROM clean WHERE status='REFUNDED' GROUP BY 1)
SELECT c.*, coalesce(ref.refund,0) AS refund,
  hour(c.ts) < 4 AS night,
  c.ts >= TIMESTAMP '2026-09-28' AS post,
  0.22*(c.gmv-c.discount)+c.fee - h.rider_cost_per_order - 7 AS margin_before_store
FROM clean c
JOIN read_csv('cost_rider_by_hour.csv') h ON h.hour = hour(c.ts)
LEFT JOIN ref USING (order_id)
WHERE c.status='DELIVERED';

-- Night store cost: every night-enabled store, every night since launch
CREATE OR REPLACE TABLE store_cost AS
SELECT s.city, count(*) * 2300.0 *
  (SELECT date_diff('day', DATE '2026-09-28', max(ts)::DATE) + 1 FROM o WHERE night) AS cost
FROM read_csv('stores.csv') s WHERE s.night_enabled GROUP BY 1;

-- Q1
SELECT count(*) AS q1_delivered_orders FROM o;
-- Q2
SELECT city, round(sum(gmv)-sum(refund),2) AS q2_net_gmv FROM o WHERE post GROUP BY 1 ORDER BY 2 DESC;
-- Q3, Q4, Q5, Q9
SELECT round(100.0*avg(night::INT),2) AS q3_night_share_pct FROM o WHERE post;
SELECT night, count(*) AS orders, round(avg(gmv),2) AS q4_aov,
  round(100.0*avg((delivered<=promised)::INT),2) AS q5_on_time_pct,
  round(100.0*sum(refund)/sum(gmv),2) AS q9_refund_pct
FROM o WHERE post GROUP BY 1;
-- Q6
SELECT night, round((sum(margin_before_store) - CASE WHEN night THEN (SELECT sum(cost) FROM store_cost) ELSE 0 END)/count(*),2) AS q6_cm_per_order
FROM o WHERE post GROUP BY night;
-- Q7
SELECT city, round((sum(margin_before_store)-any_value(s.cost))/count(*),2) AS q7_night_cm_per_order
FROM o JOIN store_cost s USING (city) WHERE post AND night GROUP BY city ORDER BY 2;
-- Q8
SELECT round(100.0*avg((n>=2)::INT),2) AS q8_night_repeat_pct
FROM (SELECT customer_id, count(*) n FROM o WHERE post AND night GROUP BY 1);
-- Q10, Q11
SELECT (SELECT count(*) FROM std)-(SELECT count(*) FROM dedup) AS q10_duplicates_removed;
SELECT count(*) AS q11_utc_rows FROM raw WHERE created_at LIKE '%Z';
-- Q12
WITH n AS (SELECT customer_id, count(*) n FROM o WHERE post AND night GROUP BY 1)
SELECT experiment_group, count(*) AS users, sum(coalesce(n,0)) AS night_orders,
  round(avg(coalesce(n,0)),4) AS q12_per_user
FROM read_csv('experiment_assignment.csv') e LEFT JOIN n USING (customer_id) GROUP BY 1;
