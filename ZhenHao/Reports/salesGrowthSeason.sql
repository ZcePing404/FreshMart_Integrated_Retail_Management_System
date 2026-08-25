SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK OFF
SET HEADING ON
SET LINESIZE 190
SET PAGESIZE 100
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 15

PROMPT
PROMPT ============================================================
PROMPT SALES GROWTH AND SEASONALITY REPORT
PROMPT ============================================================


-- ================================================================
-- SECTION 1: ANNUAL SALES PERFORMANCE
-- ================================================================

TTITLE CENTER 'SALES GROWTH AND SEASONALITY REPORT' SKIP 1 -
       CENTER 'ANNUAL SALES PERFORMANCE' SKIP 2

COLUMN cal_year HEADING 'Year' FORMAT 9999
COLUMN period_scope HEADING 'Period' FORMAT A18
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN total_units_sold HEADING 'Units|Sold' FORMAT 999,999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 9,999,999,990.00
COLUMN gp_margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN avg_order_value HEADING 'Average Order|Value (RM)' FORMAT 999,990.00
COLUMN yoy_sales_growth_pct HEADING 'YoY Sales|Growth %' FORMAT S990.00

WITH DATA_END AS
(
    SELECT MAX(cal_date) AS max_date
    FROM VW_RPT_SALES_GROWTH_SEASON
),
YEARLY AS
(
    SELECT
        cal_year,
        SUM(total_orders) AS total_orders,
        SUM(total_units_sold) AS total_units_sold,
        SUM(net_sales_amount) AS net_sales,
        SUM(gross_profit_amount) AS gross_profit
    FROM VW_RPT_SALES_GROWTH_SEASON
    GROUP BY cal_year
),
YEARLY_PREVIOUS AS
(
    SELECT
        Y.*,
        LAG(net_sales) OVER (
            ORDER BY cal_year
        ) AS previous_full_year_sales
    FROM YEARLY Y
),
PREVIOUS_YTD AS
(
    SELECT
        SUM(V.net_sales_amount) AS previous_ytd_sales
    FROM VW_RPT_SALES_GROWTH_SEASON V,
         DATA_END D
    WHERE V.cal_date >=
          ADD_MONTHS(TRUNC(D.max_date, 'YEAR'), -12)
      AND V.cal_date <=
          ADD_MONTHS(D.max_date, -12)
)
SELECT
    Y.cal_year,

    CASE
        WHEN Y.cal_year =
             EXTRACT(YEAR FROM D.max_date)
        THEN
            'YTD TO ' || TO_CHAR(D.max_date, 'DD-MON')
        ELSE
            'FULL YEAR'
    END AS period_scope,

    Y.total_orders,
    Y.total_units_sold,

    ROUND(
        Y.net_sales,
        2
    ) AS net_sales,

    ROUND(
        Y.gross_profit,
        2
    ) AS gross_profit,

    ROUND(
        Y.gross_profit /
        NULLIF(Y.net_sales, 0) * 100,
        2
    ) AS gp_margin_pct,

    ROUND(
        Y.net_sales /
        NULLIF(Y.total_orders, 0),
        2
    ) AS avg_order_value,

    CASE
        WHEN Y.cal_year =
             (SELECT MIN(cal_year) FROM YEARLY)
        THEN NULL

        WHEN Y.cal_year =
             EXTRACT(YEAR FROM D.max_date)
        THEN
            ROUND(
                (Y.net_sales - P.previous_ytd_sales) /
                NULLIF(P.previous_ytd_sales, 0) * 100,
                2
            )

        ELSE
            ROUND(
                (Y.net_sales - Y.previous_full_year_sales) /
                NULLIF(Y.previous_full_year_sales, 0) * 100,
                2
            )
    END AS yoy_sales_growth_pct

FROM YEARLY_PREVIOUS Y,
     DATA_END D,
     PREVIOUS_YTD P

ORDER BY Y.cal_year;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 2: CURRENT YTD VS COMPARABLE PRIOR-YEAR PERIOD
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'CURRENT YTD VS COMPARABLE PRIOR-YEAR PERIOD' SKIP 2

COLUMN metric HEADING 'Performance Metric' FORMAT A22
COLUMN previous_period HEADING 'Previous|Period' FORMAT 999,999,999.99
COLUMN current_period HEADING 'Current|Period' FORMAT 999,999,999.99
COLUMN growth_pct HEADING 'Change|%' FORMAT S990.00

WITH DATA_END AS
(
    SELECT MAX(cal_date) AS max_date
    FROM VW_RPT_SALES_GROWTH_SEASON
),
CURRENT_PERIOD AS
(
    SELECT
        SUM(V.total_orders) AS orders,
        SUM(V.total_units_sold) AS units,
        SUM(V.net_sales_amount) AS sales,
        SUM(V.gross_profit_amount) AS profit
    FROM VW_RPT_SALES_GROWTH_SEASON V,
         DATA_END D
    WHERE V.cal_date >= TRUNC(D.max_date, 'YEAR')
      AND V.cal_date <= D.max_date
),
PREVIOUS_PERIOD AS
(
    SELECT
        SUM(V.total_orders) AS orders,
        SUM(V.total_units_sold) AS units,
        SUM(V.net_sales_amount) AS sales,
        SUM(V.gross_profit_amount) AS profit
    FROM VW_RPT_SALES_GROWTH_SEASON V,
         DATA_END D
    WHERE V.cal_date >=
          ADD_MONTHS(TRUNC(D.max_date, 'YEAR'), -12)
      AND V.cal_date <=
          ADD_MONTHS(D.max_date, -12)
)
SELECT
    'TOTAL ORDERS' AS metric,
    P.orders AS previous_period,
    C.orders AS current_period,
    ROUND(
        (C.orders - P.orders) /
        P.orders * 100,
        2
    ) AS growth_pct
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P

UNION ALL

SELECT
    'UNITS SOLD',
    P.units,
    C.units,
    ROUND(
        (C.units - P.units) /
        P.units * 100,
        2
    )
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P

UNION ALL

SELECT
    'NET SALES (RM)',
    P.sales,
    C.sales,
    ROUND(
        (C.sales - P.sales) /
        P.sales * 100,
        2
    )
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P

UNION ALL

SELECT
    'GROSS PROFIT (RM)',
    P.profit,
    C.profit,
    ROUND(
        (C.profit - P.profit) /
        P.profit * 100,
        2
    )
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P

UNION ALL

SELECT
    'AVG ORDER VALUE',
    ROUND(
        P.sales / P.orders,
        2
    ),
    ROUND(
        C.sales / C.orders,
        2
    ),
    ROUND(
        (
            (C.sales / C.orders) -
            (P.sales / P.orders)
        ) /
        (P.sales / P.orders) * 100,
        2
    )
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P

UNION ALL

SELECT
    'UNITS PER ORDER',
    ROUND(
        P.units / P.orders,
        2
    ),
    ROUND(
        C.units / C.orders,
        2
    ),
    ROUND(
        (
            (C.units / C.orders) -
            (P.units / P.orders)
        ) /
        (P.units / P.orders) * 100,
        2
    )
FROM CURRENT_PERIOD C,
     PREVIOUS_PERIOD P;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 3: TOP MONTHLY SALES PERIODS
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'TOP MONTHLY SALES PERIODS' SKIP 2

COLUMN cal_year_month HEADING 'Month' FORMAT A10
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN total_units_sold HEADING 'Units|Sold' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00

SELECT *
FROM
(
    SELECT
        cal_year_month,

        SUM(total_orders)
            AS total_orders,

        SUM(total_units_sold)
            AS total_units_sold,

        ROUND(
            SUM(net_sales_amount),
            2
        ) AS net_sales,

        ROUND(
            SUM(gross_profit_amount),
            2
        ) AS gross_profit

    FROM VW_RPT_SALES_GROWTH_SEASON

    GROUP BY cal_year_month

    ORDER BY SUM(net_sales_amount) DESC
)
WHERE ROWNUM <= 10;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 4: FESTIVE SEASON PERFORMANCE
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'FESTIVE SEASON SALES PERFORMANCE' SKIP 2

COLUMN festive_event HEADING 'Festive Period' FORMAT A22
COLUMN number_of_days HEADING 'No. of|Days' FORMAT 999,999
COLUMN avg_orders_per_day HEADING 'Avg Orders|Per Day' FORMAT 999,990.00
COLUMN avg_sales_per_day HEADING 'Avg Sales/Day|(RM)' FORMAT 999,999.99
COLUMN avg_profit_per_day HEADING 'Avg Profit/Day|(RM)' FORMAT 999,999.99
COLUMN sales_uplift_pct HEADING 'Sales Uplift|vs Normal %' FORMAT S990.00

WITH NORMAL_PERIOD AS
(
    SELECT
        avg_sales_per_day AS normal_sales
    FROM VW_RPT_FESTIVE_SALES
    WHERE festive_event = 'NO FESTIVE EVENT'
)
SELECT
    F.festive_event,
    F.number_of_days,
    F.avg_orders_per_day,
    F.avg_sales_per_day,
    F.avg_profit_per_day,

    CASE
        WHEN F.festive_event = 'NO FESTIVE EVENT'
        THEN 0

        ELSE
            ROUND(
                (F.avg_sales_per_day - N.normal_sales) /
                N.normal_sales * 100,
                2
            )
    END AS sales_uplift_pct

FROM VW_RPT_FESTIVE_SALES F,
     NORMAL_PERIOD N

ORDER BY F.avg_sales_per_day DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 5: BRANCH SALES CONTRIBUTION
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'BRANCH SALES CONTRIBUTION SUMMARY' SKIP 2

COLUMN branchID HEADING 'Branch ID' FORMAT A10
COLUMN branchName HEADING 'Branch' FORMAT A20
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 9,999,999,990.00
COLUMN gp_margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN sales_share_pct HEADING 'Sales|Share %' FORMAT 990.00

WITH BRANCH_PERFORMANCE AS
(
    SELECT
        branchID,
        branchName,
        SUM(total_orders) AS total_orders,
        SUM(net_sales_amount) AS net_sales,
        SUM(gross_profit_amount) AS gross_profit
    FROM VW_RPT_SALES_GROWTH_SEASON
    GROUP BY
        branchID,
        branchName
)
SELECT
    branchID,
    branchName,
    total_orders,

    ROUND(
        net_sales,
        2
    ) AS net_sales,

    ROUND(
        gross_profit,
        2
    ) AS gross_profit,

    ROUND(
        gross_profit /
        NULLIF(net_sales, 0) * 100,
        2
    ) AS gp_margin_pct,

    ROUND(
        net_sales /
        NULLIF(
            SUM(net_sales) OVER (),
            0
        ) * 100,
        2
    ) AS sales_share_pct

FROM BRANCH_PERFORMANCE

ORDER BY net_sales DESC;

TTITLE OFF
CLEAR COLUMNS


PROMPT
PROMPT ============================================================
PROMPT END OF SALES GROWTH AND SEASONALITY REPORT
PROMPT ============================================================

SET FEEDBACK ON
SET VERIFY ON