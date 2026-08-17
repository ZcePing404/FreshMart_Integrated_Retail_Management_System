SET PAGESIZE 45
SET LINESIZE 140
SET VERIFY OFF
SET FEEDBACK ON
SET ECHO OFF
SET TAB OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
TTITLE OFF

ACCEPT p_start_year NUMBER PROMPT 'Enter campaign start year (e.g. 2020): '
ACCEPT p_end_year   NUMBER PROMPT 'Enter campaign end year (e.g. 2026): '

COLUMN run_dt NOPRINT NEW_VALUE run_dt
SELECT TO_CHAR(SYSDATE,'DD-MON-YY') AS run_dt FROM dual;

-- Remove SQL*Plus numeric left-padding from the title years.
COLUMN title_start_year NOPRINT NEW_VALUE title_start_year
COLUMN title_end_year   NOPRINT NEW_VALUE title_end_year
SELECT TO_CHAR(TO_NUMBER('&p_start_year'),'FM9999') AS title_start_year,
       TO_CHAR(TO_NUMBER('&p_end_year'),'FM9999')   AS title_end_year
FROM dual;

-- ============================================================
-- MAIN REPORT
-- Compact management summary.
--
-- PRE/DURING/POST units, during sales, discount, during gross
-- profit and phase margin are kept in the drill-down only.
-- This removes duplicated detail and keeps the report within
-- a normal terminal width.
-- ============================================================

COLUMN roi_rank HEADING 'RANK' FORMAT 99
COLUMN promotion_name HEADING 'PROMOTION' FORMAT A30
COLUMN promotion_type HEADING 'TYPE' FORMAT A15
COLUMN campaign_period HEADING 'CAMPAIGN PERIOD' FORMAT A22
COLUMN incremental_profit HEADING 'INCR PROFIT (RM)' FORMAT 999,990.99
COLUMN budget_amount HEADING 'BUDGET (RM)' FORMAT 999,990.99
COLUMN roi_pct HEADING 'ROI (%)' FORMAT 990.0
COLUMN top_tier HEADING 'TOP TIER' FORMAT A10
COLUMN top_branch HEADING 'TOP BRANCH' FORMAT A16

TTITLE ON
TTITLE LEFT '+------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'PROMOTION EFFECTIVENESS, PROFITABILITY AND ROI ANALYSIS (&title_start_year-&title_end_year)' SKIP 1 -
       LEFT '+------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 999 SQL.PNO SKIP 2

WITH
sales_limits AS (
    SELECT MIN(dd.cal_date) AS min_sales_date,
           MAX(dd.cal_date) AS max_sales_date
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
),
promo AS (
    SELECT p.promotion_key,
           p.promotionID,
           p.promotionName,
           p.promotionType,
           p.startDate,
           p.endDate,
           p.campaignChannel,
           p.budgetAmount,
           (TRUNC(p.endDate) - TRUNC(p.startDate) + 1) AS campaign_days,
           GREATEST(
               sl.min_sales_date,
               TRUNC(p.startDate) -
               (TRUNC(p.endDate) - TRUNC(p.startDate) + 1)
           ) AS pre_start,
           LEAST(
               sl.max_sales_date,
               TRUNC(p.endDate) +
               (TRUNC(p.endDate) - TRUNC(p.startDate) + 1)
           ) AS post_end
    FROM promotion_dim p
    CROSS JOIN sales_limits sl
    WHERE p.promotion_key <> 0
      AND EXTRACT(YEAR FROM p.startDate)
          BETWEEN &p_start_year AND &p_end_year
      AND p.endDate <= sl.max_sales_date
),
promo_products AS (
    SELECT DISTINCT sf.promotion_key,
           pd.productID
    FROM sales_fact sf
    JOIN product_dim pd
      ON pd.product_key = sf.product_key
    WHERE sf.promotion_key <> 0
),
relevant_sales AS (
    SELECT p.promotion_key,
           p.promotionName,
           p.promotionType,
           p.startDate,
           p.endDate,
           p.campaignChannel,
           p.budgetAmount,
           p.campaign_days,
           p.pre_start,
           p.post_end,
           dd.cal_date,
           sf.orderID,
           sf.salesChannel,
           sf.quantitySold,
           sf.netSalesAmount,
           sf.discountAmount,
           sf.grossProfitAmount,
           cd.membershipTier,
           bd.branchName,
           CASE
               WHEN dd.cal_date BETWEEN p.pre_start
                                    AND TRUNC(p.startDate)-1
                    AND sf.promotion_key = 0
               THEN 'PRE'
               WHEN dd.cal_date BETWEEN TRUNC(p.startDate)
                                    AND TRUNC(p.endDate)
                    AND sf.promotion_key = p.promotion_key
               THEN 'DURING'
               WHEN dd.cal_date BETWEEN TRUNC(p.endDate)+1
                                    AND p.post_end
                    AND sf.promotion_key = 0
               THEN 'POST'
           END AS phase
    FROM promo p
    JOIN promo_products pp
      ON pp.promotion_key = p.promotion_key
    JOIN product_dim spd
      ON spd.productID = pp.productID
    JOIN sales_fact sf
      ON sf.product_key = spd.product_key
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    JOIN customer_dim cd
      ON cd.customer_key = sf.customer_key
    JOIN branch_dim bd
      ON bd.branch_key = sf.branch_key
    WHERE dd.cal_date BETWEEN p.pre_start AND p.post_end
      AND (
            p.campaignChannel = 'ALL'
         OR (p.campaignChannel = 'IN_STORE'
             AND sf.salesChannel = 'IN_STORE')
         OR (p.campaignChannel = 'ONLINE'
             AND sf.salesChannel IN ('WEB','MOBILE_APP'))
      )
      AND (
            (dd.cal_date BETWEEN p.pre_start
                             AND TRUNC(p.startDate)-1
             AND sf.promotion_key = 0)
         OR (dd.cal_date BETWEEN TRUNC(p.startDate)
                             AND TRUNC(p.endDate)
             AND sf.promotion_key = p.promotion_key)
         OR (dd.cal_date BETWEEN TRUNC(p.endDate)+1
                             AND p.post_end
             AND sf.promotion_key = 0)
      )
),
phase_metrics AS (
    SELECT promotion_key,
           SUM(CASE WHEN phase='PRE'
                    THEN grossProfitAmount ELSE 0 END) AS pre_profit,
           SUM(CASE WHEN phase='DURING'
                    THEN grossProfitAmount ELSE 0 END) AS during_profit,
           SUM(CASE WHEN phase='POST'
                    THEN grossProfitAmount ELSE 0 END) AS post_profit
    FROM relevant_sales
    GROUP BY promotion_key
),
response_tier AS (
    SELECT promotion_key,
           membershipTier,
           ROW_NUMBER() OVER (
               PARTITION BY promotion_key
               ORDER BY SUM(netSalesAmount) DESC, membershipTier
           ) AS rn
    FROM relevant_sales
    WHERE phase = 'DURING'
    GROUP BY promotion_key, membershipTier
),
response_branch AS (
    SELECT promotion_key,
           branchName,
           ROW_NUMBER() OVER (
               PARTITION BY promotion_key
               ORDER BY SUM(netSalesAmount) DESC, branchName
           ) AS rn
    FROM relevant_sales
    WHERE phase = 'DURING'
    GROUP BY promotion_key, branchName
),
calc AS (
    SELECT p.*,
           NVL(pm.during_profit,0) AS during_profit,
           CASE
               WHEN (
                   (TRUNC(p.startDate) - p.pre_start)
                   + (p.post_end - TRUNC(p.endDate))
               ) > 0
               THEN
                   (NVL(pm.pre_profit,0) + NVL(pm.post_profit,0))
                   / (
                       (TRUNC(p.startDate) - p.pre_start)
                       + (p.post_end - TRUNC(p.endDate))
                   )
           END AS baseline_daily_profit
    FROM promo p
    LEFT JOIN phase_metrics pm
      ON pm.promotion_key = p.promotion_key
),
final_calc AS (
    SELECT c.*,
           ROUND(
               c.during_profit
               - (c.baseline_daily_profit * c.campaign_days),
               2
           ) AS incremental_profit,
           ROUND(
               (
                   (
                       c.during_profit
                       - (c.baseline_daily_profit * c.campaign_days)
                   )
                   - c.budgetAmount
               )
               / NULLIF(c.budgetAmount,0)
               * 100,
               1
           ) AS roi_pct
    FROM calc c
)
SELECT RANK() OVER (
           ORDER BY f.roi_pct DESC NULLS LAST
       ) AS roi_rank,
       f.promotionName AS promotion_name,
       f.promotionType AS promotion_type,
       TO_CHAR(f.startDate,'DD-MON-YY')
       || ' to ' ||
       TO_CHAR(f.endDate,'DD-MON-YY') AS campaign_period,
       f.incremental_profit,
       f.budgetAmount AS budget_amount,
       f.roi_pct,
       rt.membershipTier AS top_tier,
       rb.branchName AS top_branch
FROM final_calc f
LEFT JOIN response_tier rt
       ON rt.promotion_key = f.promotion_key
      AND rt.rn = 1
LEFT JOIN response_branch rb
       ON rb.promotion_key = f.promotion_key
      AND rb.rn = 1
ORDER BY roi_rank, promotion_name;

PROMPT
PROMPT ============================================================
PROMPT PRE / DURING / POST DRILL-DOWN FOR ONE PROMOTION
PROMPT ============================================================
ACCEPT p_promo CHAR PROMPT 'Enter promotion name exactly as shown above: '

CLEAR COLUMNS

-- ============================================================
-- DRILL-DOWN REPORT
-- Detailed phase measures used by the PRE/DURING/POST chart.
-- These measures are not repeated in the main report.
-- ============================================================

SET LINESIZE 110

COLUMN phase HEADING 'PHASE' FORMAT A8
COLUMN period_label HEADING 'PERIOD' FORMAT A22
COLUMN units HEADING 'UNITS' FORMAT 999,999
COLUMN orders HEADING 'ORDERS' FORMAT 999,999
COLUMN net_sales HEADING 'NET SALES (RM)' FORMAT 999,990.99
COLUMN discount_amt HEADING 'DISCOUNT (RM)' FORMAT 999,990.99
COLUMN gross_profit HEADING 'GROSS PROFIT (RM)' FORMAT 999,990.99
COLUMN margin_pct HEADING 'MARGIN (%)' FORMAT 990.0

TTITLE LEFT '+------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'PROMOTION PHASE DRILL-DOWN - &p_promo' SKIP 1 -
       LEFT '+------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 999 SQL.PNO SKIP 2

WITH
sales_limits AS (
    SELECT MIN(dd.cal_date) AS min_sales_date,
           MAX(dd.cal_date) AS max_sales_date
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
),
p AS (
    SELECT pm.*,
           (TRUNC(pm.endDate)-TRUNC(pm.startDate)+1) AS campaign_days,
           GREATEST(
               sl.min_sales_date,
               TRUNC(pm.startDate) -
               (TRUNC(pm.endDate)-TRUNC(pm.startDate)+1)
           ) AS pre_start,
           LEAST(
               sl.max_sales_date,
               TRUNC(pm.endDate) +
               (TRUNC(pm.endDate)-TRUNC(pm.startDate)+1)
           ) AS post_end
    FROM promotion_dim pm
    CROSS JOIN sales_limits sl
    WHERE UPPER(pm.promotionName) = UPPER('&p_promo')
      AND pm.promotion_key <> 0
),
pp AS (
    SELECT DISTINCT sf.promotion_key,
           pd.productID
    FROM sales_fact sf
    JOIN product_dim pd
      ON pd.product_key = sf.product_key
    JOIN p
      ON p.promotion_key = sf.promotion_key
),
rs AS (
    SELECT p.promotion_key,
           p.startDate,
           p.endDate,
           p.pre_start,
           p.post_end,
           dd.cal_date,
           sf.orderID,
           sf.quantitySold,
           sf.netSalesAmount,
           sf.discountAmount,
           sf.grossProfitAmount,
           CASE
               WHEN dd.cal_date BETWEEN p.pre_start
                                    AND TRUNC(p.startDate)-1
                    AND sf.promotion_key = 0
               THEN 'PRE'
               WHEN dd.cal_date BETWEEN TRUNC(p.startDate)
                                    AND TRUNC(p.endDate)
                    AND sf.promotion_key = p.promotion_key
               THEN 'DURING'
               WHEN dd.cal_date BETWEEN TRUNC(p.endDate)+1
                                    AND p.post_end
                    AND sf.promotion_key = 0
               THEN 'POST'
           END AS phase
    FROM p
    JOIN pp
      ON pp.promotion_key = p.promotion_key
    JOIN product_dim pd
      ON pd.productID = pp.productID
    JOIN sales_fact sf
      ON sf.product_key = pd.product_key
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    WHERE dd.cal_date BETWEEN p.pre_start AND p.post_end
      AND (
            p.campaignChannel = 'ALL'
         OR (p.campaignChannel = 'IN_STORE'
             AND sf.salesChannel = 'IN_STORE')
         OR (p.campaignChannel = 'ONLINE'
             AND sf.salesChannel IN ('WEB','MOBILE_APP'))
      )
      AND (
            (dd.cal_date BETWEEN p.pre_start
                             AND TRUNC(p.startDate)-1
             AND sf.promotion_key = 0)
         OR (dd.cal_date BETWEEN TRUNC(p.startDate)
                             AND TRUNC(p.endDate)
             AND sf.promotion_key = p.promotion_key)
         OR (dd.cal_date BETWEEN TRUNC(p.endDate)+1
                             AND p.post_end
             AND sf.promotion_key = 0)
      )
)
SELECT phase,
       TO_CHAR(MIN(cal_date),'DD-MON-YY')
       || ' to ' ||
       TO_CHAR(MAX(cal_date),'DD-MON-YY') AS period_label,
       SUM(quantitySold) AS units,
       COUNT(DISTINCT orderID) AS orders,
       SUM(netSalesAmount) AS net_sales,
       SUM(discountAmount) AS discount_amt,
       SUM(grossProfitAmount) AS gross_profit,
       ROUND(
           SUM(grossProfitAmount)
           / NULLIF(SUM(netSalesAmount),0)
           * 100,
           1
       ) AS margin_pct
FROM rs
GROUP BY phase
ORDER BY CASE phase
             WHEN 'PRE' THEN 1
             WHEN 'DURING' THEN 2
             ELSE 3
         END;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES

UNDEFINE p_start_year
UNDEFINE p_end_year
UNDEFINE p_promo

SET VERIFY ON

PROMPT
PROMPT Report complete.