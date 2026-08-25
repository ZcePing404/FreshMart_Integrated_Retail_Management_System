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
PROMPT SALES CHANNEL AND FULFILLMENT REPORT
PROMPT ============================================================


-- ================================================================
-- SECTION 1: SALES CHANNEL MIX BY YEAR
-- Corresponds to:
-- Chart 1 - Sales Channel Mix by Year
-- ================================================================

TTITLE CENTER 'SALES CHANNEL AND FULFILLMENT REPORT' SKIP 1 -
       CENTER 'SALES CHANNEL MIX BY YEAR' SKIP 2

COLUMN cal_year HEADING 'Year' FORMAT 9999
COLUMN period_scope HEADING 'Period' FORMAT A16
COLUMN salesChannel HEADING 'Sales Channel' FORMAT A15
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 9,999,999,990.00
COLUMN sales_share_pct HEADING 'Sales|Share %' FORMAT 990.00

WITH DATA_END AS
(
    SELECT MAX(cal_date) AS max_date
    FROM VW_RPT_CHANNEL_FULFILLMENT
),
CHANNEL_YEAR AS
(
    SELECT
        cal_year,
        salesChannel,
        SUM(total_orders) AS total_orders,
        SUM(net_sales_amount) AS net_sales,
        SUM(gross_profit_amount) AS gross_profit
    FROM VW_RPT_CHANNEL_FULFILLMENT
    GROUP BY
        cal_year,
        salesChannel
)
SELECT
    C.cal_year,

    CASE
        WHEN C.cal_year = EXTRACT(YEAR FROM D.max_date)
        THEN 'YTD TO ' || TO_CHAR(D.max_date, 'DD-MON')
        ELSE 'FULL YEAR'
    END AS period_scope,

    C.salesChannel,
    C.total_orders,

    ROUND(
        C.net_sales,
        2
    ) AS net_sales,

    ROUND(
        C.gross_profit,
        2
    ) AS gross_profit,

    ROUND(
        C.net_sales /
        SUM(C.net_sales) OVER (
            PARTITION BY C.cal_year
        ) * 100,
        2
    ) AS sales_share_pct

FROM CHANNEL_YEAR C,
     DATA_END D

WHERE C.cal_year >= 2020

ORDER BY
    C.cal_year,
    C.net_sales DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 2: SALES CHANNEL AND FULFILLMENT PERFORMANCE
-- Corresponds to:
-- Chart 2 - Net Sales by Sales Channel and Fulfillment Type
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'SALES CHANNEL AND FULFILLMENT PERFORMANCE' SKIP 2

COLUMN salesChannel HEADING 'Sales Channel' FORMAT A15
COLUMN fulfillmentType HEADING 'Fulfillment' FORMAT A15
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN total_units_sold HEADING 'Units|Sold' FORMAT 999,999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 9,999,999,990.00
COLUMN avg_order_value HEADING 'Avg Order|Value (RM)' FORMAT 999,990.00
COLUMN gp_margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN total_sales_share_pct HEADING 'Total Sales|Share %' FORMAT 990.00

WITH CHANNEL_FULFILLMENT AS
(
    SELECT
        salesChannel,
        fulfillmentType,
        SUM(total_orders) AS total_orders,
        SUM(total_units_sold) AS total_units_sold,
        SUM(net_sales_amount) AS net_sales,
        SUM(gross_profit_amount) AS gross_profit
    FROM VW_RPT_CHANNEL_FULFILLMENT
    GROUP BY
        salesChannel,
        fulfillmentType
)
SELECT
    salesChannel,
    fulfillmentType,
    total_orders,
    total_units_sold,

    ROUND(
        net_sales,
        2
    ) AS net_sales,

    ROUND(
        gross_profit,
        2
    ) AS gross_profit,

    ROUND(
        net_sales / total_orders,
        2
    ) AS avg_order_value,

    ROUND(
        gross_profit / net_sales * 100,
        2
    ) AS gp_margin_pct,

    ROUND(
        net_sales /
        SUM(net_sales) OVER () * 100,
        2
    ) AS total_sales_share_pct

FROM CHANNEL_FULFILLMENT

ORDER BY net_sales DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 3: DIGITAL ORDER FULFILLMENT MIX
-- Corresponds to:
-- Chart 3 - Digital Order Fulfillment Mix
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'DIGITAL ORDER FULFILLMENT MIX' SKIP 2

COLUMN salesChannel HEADING 'Digital Channel' FORMAT A15
COLUMN fulfillmentType HEADING 'Fulfillment' FORMAT A15
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN order_share_pct HEADING 'Order|Share %' FORMAT 990.00
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN sales_share_pct HEADING 'Sales|Share %' FORMAT 990.00
COLUMN avg_order_value HEADING 'Avg Order|Value (RM)' FORMAT 999,990.00

WITH DIGITAL_FULFILLMENT AS
(
    SELECT
        salesChannel,
        fulfillmentType,
        SUM(total_orders) AS total_orders,
        SUM(net_sales_amount) AS net_sales
    FROM VW_RPT_CHANNEL_FULFILLMENT
    WHERE salesChannel IN ('WEB', 'MOBILE_APP')
    GROUP BY
        salesChannel,
        fulfillmentType
)
SELECT
    salesChannel,
    fulfillmentType,
    total_orders,

    ROUND(
        total_orders /
        SUM(total_orders) OVER (
            PARTITION BY salesChannel
        ) * 100,
        2
    ) AS order_share_pct,

    ROUND(
        net_sales,
        2
    ) AS net_sales,

    ROUND(
        net_sales /
        SUM(net_sales) OVER (
            PARTITION BY salesChannel
        ) * 100,
        2
    ) AS sales_share_pct,

    ROUND(
        net_sales / total_orders,
        2
    ) AS avg_order_value

FROM DIGITAL_FULFILLMENT

ORDER BY
    salesChannel,
    total_orders DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 4: OVERALL CHANNEL PERFORMANCE SUMMARY
-- Additional management summary
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'OVERALL SALES CHANNEL PERFORMANCE' SKIP 2

COLUMN salesChannel HEADING 'Sales Channel' FORMAT A15
COLUMN total_orders HEADING 'Total|Orders' FORMAT 999,999
COLUMN total_units_sold HEADING 'Units|Sold' FORMAT 999,999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 9,999,999,990.00
COLUMN avg_order_value HEADING 'Avg Order|Value (RM)' FORMAT 999,990.00
COLUMN gp_margin_pct HEADING 'GP|Margin %' FORMAT 990.00
COLUMN sales_share_pct HEADING 'Sales|Share %' FORMAT 990.00

WITH CHANNEL_TOTAL AS
(
    SELECT
        salesChannel,
        SUM(total_orders) AS total_orders,
        SUM(total_units_sold) AS total_units_sold,
        SUM(net_sales_amount) AS net_sales,
        SUM(gross_profit_amount) AS gross_profit
    FROM VW_RPT_CHANNEL_FULFILLMENT
    GROUP BY salesChannel
)
SELECT
    salesChannel,
    total_orders,
    total_units_sold,

    ROUND(
        net_sales,
        2
    ) AS net_sales,

    ROUND(
        gross_profit,
        2
    ) AS gross_profit,

    ROUND(
        net_sales / total_orders,
        2
    ) AS avg_order_value,

    ROUND(
        gross_profit / net_sales * 100,
        2
    ) AS gp_margin_pct,

    ROUND(
        net_sales /
        SUM(net_sales) OVER () * 100,
        2
    ) AS sales_share_pct

FROM CHANNEL_TOTAL

ORDER BY net_sales DESC;

TTITLE OFF
CLEAR COLUMNS


PROMPT
PROMPT ============================================================
PROMPT END OF SALES CHANNEL AND FULFILLMENT REPORT
PROMPT ============================================================

SET FEEDBACK ON
SET VERIFY ON