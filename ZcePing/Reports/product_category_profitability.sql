SET PAGESIZE 40
SET LINESIZE 150
SET VERIFY OFF
SET FEEDBACK ON
SET ECHO OFF
SET TAB OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
TTITLE OFF

ACCEPT p_report_year NUMBER PROMPT 'Enter report year (e.g. 2025): '

COLUMN run_dt NOPRINT NEW_VALUE run_dt
SELECT TO_CHAR(SYSDATE,'DD-MON-YY') AS run_dt FROM dual;

COLUMN title_year NOPRINT NEW_VALUE title_year
SELECT TO_CHAR(TO_NUMBER('&p_report_year'), 'FM9999') AS title_year
FROM dual;

COLUMN profit_rank       HEADING 'RANK ' FORMAT 999
COLUMN category_name     HEADING 'CATEGORY' FORMAT A22
COLUMN units_sold        HEADING 'UNITS' FORMAT 999,999,990
COLUMN net_revenue       HEADING 'NET REVENUE|(RM)' FORMAT 999,999,990.99
COLUMN total_cost        HEADING 'TOTAL COST|(RM)' FORMAT 999,999,990.99
COLUMN gross_profit      HEADING 'GROSS PROFIT|(RM)' FORMAT 999,999,990.99
COLUMN gross_margin_pct  HEADING 'MARGIN|(%)' FORMAT 990.0
COLUMN yoy_profit_pct    HEADING 'YOY PROFIT|(%)' FORMAT 990.0 NULL '         -'
COLUMN promo_margin_pct  HEADING 'PROMO|MARGIN|(%)' FORMAT 990.0 NULL '     -'
COLUMN nonpromo_margin_pct HEADING 'NON-PROMO|MARGIN|(%)' FORMAT 990.0 NULL '        -'
COLUMN top_tier          HEADING 'TOP TIER' FORMAT A12
COLUMN tier_share_pct    HEADING 'TIER SHARE|(%)' FORMAT 990.0 NULL '         -'

BREAK ON profit_rank ON REPORT
COMPUTE SUM LABEL 'TOTAL' OF units_sold net_revenue total_cost gross_profit ON REPORT

TTITLE ON
TTITLE LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'PRODUCT AND CATEGORY PROFITABILITY ANALYSIS (Year: &title_year)' SKIP 1 -
       LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 99999 SQL.PNO SKIP 2

WITH
sales_bounds AS (
    SELECT MAX(dd.cal_date) AS max_sales_date
    FROM sales_fact sf
    JOIN date_dim dd ON dd.date_key = sf.date_key
    WHERE dd.cal_year = &p_report_year
),
periods AS (
    SELECT DATE '&p_report_year-01-01' AS curr_start,
           LEAST(DATE '&p_report_year-12-31', max_sales_date) AS curr_end,
           ADD_MONTHS(DATE '&p_report_year-01-01', -12) AS prev_start,
           ADD_MONTHS(LEAST(DATE '&p_report_year-12-31', max_sales_date), -12) AS prev_end
    FROM sales_bounds
),
base AS (
    SELECT dd.cal_date,
           dd.cal_year,
           pd.productID,
           pd.productName,
           pd.categoryName,
           cd.membershipTier,
           bd.branchName,
           sf.promotion_key,
           sf.quantitySold,
           sf.netSalesAmount,
           sf.costAmount,
           sf.grossProfitAmount
    FROM sales_fact sf
    JOIN date_dim dd      ON dd.date_key = sf.date_key
    JOIN product_dim pd   ON pd.product_key = sf.product_key
    JOIN customer_dim cd  ON cd.customer_key = sf.customer_key
    JOIN branch_dim bd    ON bd.branch_key = sf.branch_key
    CROSS JOIN periods p
    WHERE dd.cal_date BETWEEN p.prev_start AND p.curr_end
),
current_category AS (
    SELECT b.categoryName,
           SUM(b.quantitySold) AS units_sold,
           SUM(b.netSalesAmount) AS net_revenue,
           SUM(b.costAmount) AS total_cost,
           SUM(b.grossProfitAmount) AS gross_profit,
           ROUND(SUM(b.grossProfitAmount) / NULLIF(SUM(b.netSalesAmount),0) * 100,1) AS gross_margin_pct,
           ROUND(SUM(CASE WHEN b.promotion_key <> 0 THEN b.grossProfitAmount END)
                 / NULLIF(SUM(CASE WHEN b.promotion_key <> 0 THEN b.netSalesAmount END),0) * 100,1) AS promo_margin_pct,
           ROUND(SUM(CASE WHEN b.promotion_key = 0 THEN b.grossProfitAmount END)
                 / NULLIF(SUM(CASE WHEN b.promotion_key = 0 THEN b.netSalesAmount END),0) * 100,1) AS nonpromo_margin_pct
    FROM base b
    CROSS JOIN periods p
    WHERE b.cal_date BETWEEN p.curr_start AND p.curr_end
    GROUP BY b.categoryName
),
yearly_profit AS (
    SELECT b.categoryName,
           b.cal_year,
           SUM(b.grossProfitAmount) AS gross_profit
    FROM base b
    CROSS JOIN periods p
    WHERE (b.cal_date BETWEEN p.prev_start AND p.prev_end)
       OR (b.cal_date BETWEEN p.curr_start AND p.curr_end)
    GROUP BY b.categoryName, b.cal_year
),
yoy_calc AS (
    SELECT categoryName,
           cal_year,
           gross_profit,
           LAG(gross_profit) OVER (PARTITION BY categoryName ORDER BY cal_year) AS prior_profit
    FROM yearly_profit
),
yoy_end AS (
    SELECT categoryName,
           ROUND((gross_profit - prior_profit) / NULLIF(prior_profit,0) * 100,1) AS yoy_profit_pct
    FROM yoy_calc
    WHERE cal_year = &p_report_year
),
tier_sales AS (
    SELECT b.categoryName,
           b.membershipTier,
           SUM(b.netSalesAmount) AS tier_sales
    FROM base b
    CROSS JOIN periods p
    WHERE b.cal_date BETWEEN p.curr_start AND p.curr_end
    GROUP BY b.categoryName, b.membershipTier
),
tier_ranked AS (
    SELECT ts.*,
           SUM(ts.tier_sales) OVER (PARTITION BY ts.categoryName) AS category_sales,
           ROW_NUMBER() OVER (PARTITION BY ts.categoryName ORDER BY ts.tier_sales DESC, ts.membershipTier) AS rn
    FROM tier_sales ts
),
top_tier AS (
    SELECT categoryName,
           membershipTier AS top_tier,
           ROUND(tier_sales / NULLIF(category_sales,0) * 100,1) AS tier_share_pct
    FROM tier_ranked
    WHERE rn = 1
)
SELECT RANK() OVER (ORDER BY c.gross_profit DESC) AS profit_rank,
       c.categoryName AS category_name,
       c.units_sold,
       c.net_revenue,
       c.total_cost,
       c.gross_profit,
       c.gross_margin_pct,
       y.yoy_profit_pct,
       c.promo_margin_pct,
       c.nonpromo_margin_pct,
       t.top_tier,
       t.tier_share_pct
FROM current_category c
LEFT JOIN yoy_end y ON y.categoryName = c.categoryName
LEFT JOIN top_tier t ON t.categoryName = c.categoryName
ORDER BY profit_rank, category_name;

PROMPT
PROMPT ============================================================
PROMPT PRODUCT DRILL-DOWN WITHIN A SELECTED CATEGORY
PROMPT ============================================================
ACCEPT p_category CHAR PROMPT 'Enter category name exactly as shown above: '

CLEAR COLUMNS
COLUMN product_rank      HEADING 'RANK ' FORMAT 999
COLUMN product_id        HEADING 'PRODUCT ID' FORMAT A14
COLUMN product_name      HEADING 'PRODUCT' FORMAT A30
COLUMN units_sold        HEADING 'UNITS' FORMAT 999,999,990
COLUMN net_revenue       HEADING 'NET REVENUE|(RM)' FORMAT 999,999,990.99
COLUMN gross_profit      HEADING 'GROSS PROFIT|(RM)' FORMAT 999,999,990.99
COLUMN gross_margin_pct  HEADING 'MARGIN|(%)' FORMAT 990.0
COLUMN promo_margin_pct  HEADING 'PROMO|MARGIN|(%)' FORMAT 990.0 NULL '     -'
COLUMN top_tier          HEADING 'TOP TIER' FORMAT A12
COLUMN top_branch        HEADING 'TOP BRANCH' FORMAT A24

BREAK ON product_rank ON REPORT
TTITLE LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'PRODUCT PROFITABILITY DRILL-DOWN - &p_category (Year: &title_year)' SKIP 1 -
       LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 999 SQL.PNO SKIP 2

WITH
sales_bounds AS (
    SELECT MAX(dd.cal_date) AS max_sales_date
    FROM sales_fact sf JOIN date_dim dd ON dd.date_key = sf.date_key
    WHERE dd.cal_year = &p_report_year
),
periods AS (
    SELECT DATE '&p_report_year-01-01' AS curr_start,
           LEAST(DATE '&p_report_year-12-31', max_sales_date) AS curr_end
    FROM sales_bounds
),
base AS (
    SELECT pd.productID, pd.productName, pd.categoryName,
           cd.membershipTier, bd.branchName, sf.promotion_key,
           sf.quantitySold, sf.netSalesAmount, sf.grossProfitAmount
    FROM sales_fact sf
    JOIN date_dim dd ON dd.date_key = sf.date_key
    JOIN product_dim pd ON pd.product_key = sf.product_key
    JOIN customer_dim cd ON cd.customer_key = sf.customer_key
    JOIN branch_dim bd ON bd.branch_key = sf.branch_key
    CROSS JOIN periods p
    WHERE dd.cal_date BETWEEN p.curr_start AND p.curr_end
      AND UPPER(pd.categoryName) = UPPER('&p_category')
),
product_summary AS (
    SELECT productID, productName,
           SUM(quantitySold) AS units_sold,
           SUM(netSalesAmount) AS net_revenue,
           SUM(grossProfitAmount) AS gross_profit,
           ROUND(SUM(grossProfitAmount)/NULLIF(SUM(netSalesAmount),0)*100,1) AS gross_margin_pct,
           ROUND(SUM(CASE WHEN promotion_key <> 0 THEN grossProfitAmount END)
                 / NULLIF(SUM(CASE WHEN promotion_key <> 0 THEN netSalesAmount END),0)*100,1) AS promo_margin_pct
    FROM base
    GROUP BY productID, productName
),
tier_rank AS (
    SELECT productID, membershipTier,
           ROW_NUMBER() OVER (PARTITION BY productID ORDER BY SUM(netSalesAmount) DESC, membershipTier) rn
    FROM base
    GROUP BY productID, membershipTier
),
branch_rank AS (
    SELECT productID, branchName,
           ROW_NUMBER() OVER (PARTITION BY productID ORDER BY SUM(netSalesAmount) DESC, branchName) rn
    FROM base
    GROUP BY productID, branchName
)
SELECT RANK() OVER (ORDER BY ps.gross_profit DESC) AS product_rank,
       ps.productID AS product_id,
       ps.productName AS product_name,
       ps.units_sold,
       ps.net_revenue,
       ps.gross_profit,
       ps.gross_margin_pct,
       ps.promo_margin_pct,
       tr.membershipTier AS top_tier,
       br.branchName AS top_branch
FROM product_summary ps
LEFT JOIN tier_rank tr ON tr.productID = ps.productID AND tr.rn = 1
LEFT JOIN branch_rank br ON br.productID = ps.productID AND br.rn = 1
ORDER BY product_rank, product_name;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_report_year
UNDEFINE p_category
SET VERIFY ON
PROMPT
PROMPT Report complete.
