-- REPORT: BRANCH AND REGIONAL PERFORMANCE

SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET LINESIZE 180
SET PAGESIZE 100
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12

ACCEPT p_year NUMBER PROMPT 'Enter report year (2020-2026): '

TTITLE CENTER 'BRANCH AND REGIONAL PERFORMANCE REPORT' SKIP 1 -
       CENTER 'REPORT YEAR: &p_year' SKIP 2

COLUMN region HEADING 'Region' FORMAT A13
COLUMN state HEADING 'State' FORMAT A15
COLUMN city HEADING 'City' FORMAT A16
COLUMN branch_name HEADING 'Branch' FORMAT A18
COLUMN completed_orders HEADING 'Completed|Orders' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN avg_order_value HEADING 'Average Order|Value (RM)' FORMAT 999,990.00
COLUMN sales_contribution_pct HEADING 'Sales|Contribution %' FORMAT 990.00
COLUMN sales_growth_pct HEADING 'YoY Sales|Growth %' FORMAT S990.00

WITH SELECTED_RANGE AS
(
    SELECT
        MIN(DD.cal_date) AS period_start,
        MAX(DD.cal_date) AS period_end
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
),
CURRENT_BRANCH AS
(
    SELECT
        BD.branch_key,
        BD.branchName AS branch_name,
        BD.city,
        BD.state,
        CASE
            WHEN UPPER(BD.state) IN ('KUALA LUMPUR','SELANGOR')
                THEN 'CENTRAL'
            WHEN UPPER(BD.state) = 'PENANG'
                THEN 'NORTHERN'
            WHEN UPPER(BD.state) IN ('JOHOR','MELAKA')
                THEN 'SOUTHERN'
            WHEN UPPER(BD.state) = 'SABAH'
                THEN 'EAST MALAYSIA'
            ELSE 'OTHER'
        END AS region,
        COUNT(DISTINCT SF.orderID) AS completed_orders,
        SUM(SF.netSalesAmount) AS net_sales,
        SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
    GROUP BY
        BD.branch_key,
        BD.branchName,
        BD.city,
        BD.state
),
PREVIOUS_BRANCH AS
(
    SELECT
        BD.branchID,
        SUM(SF.netSalesAmount) AS previous_sales
    FROM SALES_FACT SF
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    CROSS JOIN SELECTED_RANGE SR
    WHERE DD.cal_date >= ADD_MONTHS(TRUNC(SR.period_start,'YEAR'),-12)
      AND DD.cal_date <= ADD_MONTHS(SR.period_end,-12)
    GROUP BY BD.branchID
),
BRANCH_METRICS AS
(
    SELECT
        CB.region,
        CB.state,
        CB.city,
        CB.branch_name,
        CB.completed_orders,
        CB.net_sales,
        CB.gross_profit,
        ROUND(CB.gross_profit / NULLIF(CB.net_sales,0) * 100, 2) AS margin_pct,
        ROUND(CB.net_sales / NULLIF(CB.completed_orders,0), 2) AS avg_order_value,
        ROUND(CB.net_sales / NULLIF(SUM(CB.net_sales) OVER (),0) * 100, 2) AS sales_contribution_pct,
        CASE
            WHEN BD.OpeningDate >
                ADD_MONTHS(TRUNC(SR.period_start, 'YEAR'), -12)
            THEN NULL
            ELSE ROUND((CB.net_sales - PB.previous_sales) / NULLIF(PB.previous_sales, 0) * 100, 2)
        END AS sales_growth_pct
    FROM CURRENT_BRANCH CB
    JOIN BRANCH_DIM BD ON CB.branch_key = BD.branch_key
    CROSS JOIN SELECTED_RANGE SR
    LEFT JOIN PREVIOUS_BRANCH PB ON BD.branchID = PB.branchID
)
SELECT
    region,
    state,
    city,
    branch_name,
    completed_orders,
    ROUND(net_sales,2) AS net_sales,
    ROUND(gross_profit,2) AS gross_profit,
    margin_pct,
    avg_order_value,
    sales_contribution_pct,
    sales_growth_pct
FROM BRANCH_METRICS
ORDER BY
    region,
    gross_profit DESC,
    branch_name;

CLEAR BREAKS

TTITLE CENTER 'REGIONAL PERFORMANCE SUMMARY' SKIP 1 -
       CENTER 'REPORT YEAR: &p_year' SKIP 2

COLUMN region_orders HEADING 'Completed|Orders' FORMAT 999,999
COLUMN region_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00
COLUMN region_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN region_margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN region_aov HEADING 'Average Order|Value (RM)' FORMAT 999,990.00
COLUMN region_contribution_pct HEADING 'Sales|Contribution %' FORMAT 990.00

WITH REGION_BRANCH AS
(
    SELECT
        CASE
            WHEN UPPER(BD.state) IN ('KUALA LUMPUR','SELANGOR')
                THEN 'CENTRAL'
            WHEN UPPER(BD.state) = 'PENANG'
                THEN 'NORTHERN'
            WHEN UPPER(BD.state) IN ('JOHOR','MELAKA')
                THEN 'SOUTHERN'
            WHEN UPPER(BD.state) = 'SABAH'
                THEN 'EAST MALAYSIA'
            ELSE 'OTHER'
        END AS region,
        COUNT(DISTINCT SF.orderID) AS completed_orders,
        SUM(SF.netSalesAmount) AS net_sales,
        SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
    GROUP BY
        CASE
            WHEN UPPER(BD.state) IN ('KUALA LUMPUR','SELANGOR')
                THEN 'CENTRAL'
            WHEN UPPER(BD.state) = 'PENANG'
                THEN 'NORTHERN'
            WHEN UPPER(BD.state) IN ('JOHOR','MELAKA')
                THEN 'SOUTHERN'
            WHEN UPPER(BD.state) = 'SABAH'
                THEN 'EAST MALAYSIA'
            ELSE 'OTHER'
        END
)
SELECT
    region,
    completed_orders AS region_orders,
    ROUND(net_sales,2) AS region_sales,
    ROUND(gross_profit,2) AS region_profit,
    ROUND(gross_profit / NULLIF(net_sales,0) * 100, 2) AS region_margin_pct,
    ROUND(net_sales / NULLIF(completed_orders,0), 2) AS region_aov,
    ROUND(net_sales / NULLIF(SUM(net_sales) OVER (),0) * 100, 2) AS region_contribution_pct
FROM REGION_BRANCH
ORDER BY region_profit DESC;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_year