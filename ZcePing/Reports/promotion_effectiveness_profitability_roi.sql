SET PAGESIZE 45
SET LINESIZE 140
SET VERIFY OFF
SET FEEDBACK ON
SET ECHO OFF
SET TAB OFF
SET DEFINE ON
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
TTITLE OFF

PROMPT 'Promotion campaign data is available from 2023 onward.'
ACCEPT p_start_year CHAR PROMPT 'Enter campaign start year (2023-2026): '
ACCEPT p_end_year   CHAR PROMPT 'Enter campaign end year (2023-2026): '

COLUMN run_dt NOPRINT NEW_VALUE run_dt
SELECT TO_CHAR(SYSDATE,'DD-MON-YY') AS run_dt FROM dual;

COLUMN title_start_year NOPRINT NEW_VALUE title_start_year
COLUMN title_end_year   NOPRINT NEW_VALUE title_end_year
SELECT TRIM('&p_start_year') AS title_start_year,
       TRIM('&p_end_year')   AS title_end_year
FROM dual;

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

/* ============================================================
   MAIN REPORT

   The expensive PRE/DURING/POST reconstruction has been removed
   from the report. It now reads the prepared summary view.
   ============================================================ */
SELECT
    RANK() OVER (ORDER BY roi_pct DESC NULLS LAST) AS roi_rank,
    promotion_name,
    promotion_type,
    TO_CHAR(start_date,'DD-MON-YY')
        || ' to ' ||
    TO_CHAR(end_date,'DD-MON-YY') AS campaign_period,
    incremental_gp AS incremental_profit,
    budget_amount,
    roi_pct,
    top_tier,
    top_branch
FROM VW_PROMOTION_ROI_SUMMARY
WHERE start_date >= TO_DATE(TRIM('&p_start_year') || '-01-01', 'YYYY-MM-DD')
  AND start_date <  ADD_MONTHS(
                         TO_DATE(TRIM('&p_end_year') || '-01-01', 'YYYY-MM-DD'),
                         12
                     )
ORDER BY roi_rank, promotion_name;

PROMPT
PROMPT ============================================================
PROMPT PRE / DURING / POST DRILL-DOWN FOR ONE PROMOTION
PROMPT ============================================================
ACCEPT p_promo CHAR PROMPT 'Enter promotion name exactly as shown above: '

CLEAR COLUMNS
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

/* ============================================================
   DRILL-DOWN

   This query is limited to ONE selected promotion before it
   touches the PRE / DURING / POST sales rows. It keeps the exact
   COUNT(DISTINCT orderID), which cannot safely be derived by
   summing order counts from product/branch/tier aggregates.
   ============================================================ */
WITH
p AS
(
    SELECT
        pm.promotion_key,
        pm.promotionName,
        pm.campaignChannel,
        pm.startDate,
        pm.endDate,
        pm.startDate - (pm.endDate - pm.startDate + 1) AS pre_start,
        pm.startDate - 1 AS pre_end,
        pm.endDate + 1 AS post_start,
        pm.endDate + (pm.endDate - pm.startDate + 1) AS post_end
    FROM promotion_dim pm
    WHERE UPPER(pm.promotionName) = UPPER('&p_promo')
      AND pm.promotion_key <> 0
),
promo_products AS
(
    SELECT
        sf.promotion_key,
        pd.productID
    FROM sales_fact sf
    JOIN product_dim pd
      ON pd.product_key = sf.product_key
    JOIN p
      ON p.promotion_key = sf.promotion_key
    GROUP BY
        sf.promotion_key,
        pd.productID
),
promo_product_keys AS
(
    SELECT
        pp.promotion_key,
        pp.productID,
        pd.product_key
    FROM promo_products pp
    JOIN product_dim pd
      ON pd.productID = pp.productID
    GROUP BY
        pp.promotion_key,
        pp.productID,
        pd.product_key
),
rs AS
(
    SELECT
        dd.cal_date,
        sf.orderID,
        sf.quantitySold,
        sf.netSalesAmount,
        sf.discountAmount,
        sf.grossProfitAmount,
        CASE
            WHEN dd.cal_date BETWEEN p.pre_start AND p.pre_end
             AND sf.promotion_key = 0
            THEN 'PRE'
            WHEN dd.cal_date BETWEEN p.startDate AND p.endDate
             AND sf.promotion_key = p.promotion_key
            THEN 'DURING'
            WHEN dd.cal_date BETWEEN p.post_start AND p.post_end
             AND sf.promotion_key = 0
            THEN 'POST'
        END AS phase
    FROM p
    JOIN promo_product_keys ppk
      ON ppk.promotion_key = p.promotion_key
    JOIN sales_fact sf
      ON sf.product_key = ppk.product_key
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
            (dd.cal_date BETWEEN p.pre_start AND p.pre_end
             AND sf.promotion_key = 0)
         OR (dd.cal_date BETWEEN p.startDate AND p.endDate
             AND sf.promotion_key = p.promotion_key)
         OR (dd.cal_date BETWEEN p.post_start AND p.post_end
             AND sf.promotion_key = 0)
      )
)
SELECT
    phase,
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
WHERE phase IS NOT NULL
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
