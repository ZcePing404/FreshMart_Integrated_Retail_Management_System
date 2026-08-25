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
PROMPT PROCUREMENT AND STOCK REPLENISHMENT REPORT
PROMPT ============================================================


-- ================================================================
-- SECTION 1: OVERALL SUPPLIER PROCUREMENT PERFORMANCE
-- Corresponds to:
-- Chart 1 - Supplier Lead Time vs Fill Rate
-- ================================================================

TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT REPORT' SKIP 1 -
       CENTER 'OVERALL SUPPLIER PROCUREMENT PERFORMANCE' SKIP 2

COLUMN supplierID HEADING 'Supplier|ID' FORMAT A10
COLUMN supplierName HEADING 'Supplier Name' FORMAT A32
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 999,999
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 999,999,999
COLUMN qty_received HEADING 'Quantity|Received' FORMAT 999,999,999
COLUMN fill_rate_pct HEADING 'Fill Rate|%' FORMAT 990.00
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00
COLUMN received_purchase_value HEADING 'Received Purchase|Value (RM)' FORMAT 9,999,999,990.00

SELECT
    supplierID,
    supplierName,
    purchase_orders,
    qty_ordered,
    qty_received,
    fill_rate_pct,
    avg_lead_time_days,
    received_purchase_value
FROM VW_RPT_SUPPLIER_SUMMARY
ORDER BY
    avg_lead_time_days ASC,
    fill_rate_pct DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 2: BRANCH STOCK AVAILABILITY
-- Corresponds to:
-- Chart 2 - Stockout Rate by Branch
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'BRANCH STOCK AVAILABILITY PERFORMANCE' SKIP 2

COLUMN branchID HEADING 'Branch|ID' FORMAT A8
COLUMN branchName HEADING 'Branch' FORMAT A18
COLUMN inventory_product_days HEADING 'Inventory|Product Days' FORMAT 999,999,999
COLUMN stockout_product_days HEADING 'Stockout|Product Days' FORMAT 999,999,999
COLUMN low_stock_product_days HEADING 'Low Stock|Product Days' FORMAT 999,999,999
COLUMN stockout_rate_pct HEADING 'Stockout|Rate %' FORMAT 990.00
COLUMN low_stock_rate_pct HEADING 'Low Stock|Rate %' FORMAT 990.00
COLUMN total_received HEADING 'Quantity|Received' FORMAT 999,999,999
COLUMN total_sold HEADING 'Quantity|Sold' FORMAT 999,999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 9,999,999,990.00

SELECT
    branchID,
    branchName,
    inventory_product_days,
    stockout_product_days,
    low_stock_product_days,
    stockout_rate_pct,
    low_stock_rate_pct,
    total_received,
    total_sold,
    net_sales
FROM VW_RPT_BRANCH_STOCKOUT_SUMMARY
ORDER BY stockout_rate_pct DESC;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 3: KEY SUPPLIER LEAD-TIME TREND
-- Corresponds to:
-- Chart 3 - Lead Time Trend of Key Suppliers
-- Uses the original VW_RPT_PROCUREMENT view
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'LEAD TIME TREND OF KEY SUPPLIERS' SKIP 2

COLUMN order_year HEADING 'Year' FORMAT A6
COLUMN supplierID HEADING 'Supplier|ID' FORMAT A10
COLUMN supplierName HEADING 'Supplier Name' FORMAT A32
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 999,999
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00
COLUMN fill_rate_pct HEADING 'Fill Rate|%' FORMAT 990.00

SELECT
    TO_CHAR(order_date, 'YYYY') AS order_year,
    supplierID,
    supplierName,

    COUNT(DISTINCT purchaseOrderID)
        AS purchase_orders,

    ROUND(
        AVG(leadTimeDays),
        2
    ) AS avg_lead_time_days,

    ROUND(
        SUM(quantityReceived) /
        SUM(quantityOrdered) * 100,
        2
    ) AS fill_rate_pct

FROM VW_RPT_PROCUREMENT

WHERE purchaseStatus <> 'CANCELLED'
  AND supplierID IN ('SUP03', 'SUP04')

GROUP BY
    TO_CHAR(order_date, 'YYYY'),
    supplierID,
    supplierName

ORDER BY
    order_year,
    supplierID;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 4: TOP STOCKOUT-PRONE PRODUCTS BY BRANCH
-- Supporting management drill-down
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'TOP STOCKOUT-PRONE PRODUCTS BY BRANCH' SKIP 2

COLUMN branchName HEADING 'Branch' FORMAT A16
COLUMN productID HEADING 'Product|ID' FORMAT A8
COLUMN productName HEADING 'Product' FORMAT A22
COLUMN categoryName HEADING 'Category' FORMAT A20
COLUMN inventory_days HEADING 'Inventory|Days' FORMAT 999,999
COLUMN stockout_days HEADING 'Stockout|Days' FORMAT 999,999
COLUMN stockout_rate_pct HEADING 'Stockout|Rate %' FORMAT 990.00
COLUMN low_stock_days HEADING 'Low Stock|Days' FORMAT 999,999
COLUMN qty_received HEADING 'Quantity|Received' FORMAT 999,999
COLUMN qty_sold HEADING 'Quantity|Sold' FORMAT 999,999
COLUMN avg_closing_stock HEADING 'Avg Closing|Stock' FORMAT 999,990.00
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00

SELECT *
FROM
(
    SELECT
        branchName,
        productID,
        productName,
        categoryName,

        COUNT(*) AS inventory_days,

        SUM(stockout_flag)
            AS stockout_days,

        ROUND(
            SUM(stockout_flag) /
            COUNT(*) * 100,
            2
        ) AS stockout_rate_pct,

        SUM(low_stock_flag)
            AS low_stock_days,

        SUM(receivedQuantity)
            AS qty_received,

        SUM(soldQuantity)
            AS qty_sold,

        ROUND(
            AVG(closingQuantity),
            2
        ) AS avg_closing_stock,

        ROUND(
            SUM(net_sales_amount),
            2
        ) AS net_sales

    FROM VW_RPT_STOCK_REPLENISHMENT

    GROUP BY
        branchName,
        productID,
        productName,
        categoryName

    ORDER BY
        SUM(stockout_flag) DESC,
        SUM(low_stock_flag) DESC
)
WHERE ROWNUM <= 15;

TTITLE OFF
CLEAR COLUMNS


PROMPT
PROMPT ============================================================
PROMPT END OF PROCUREMENT AND STOCK REPLENISHMENT REPORT
PROMPT ============================================================

SET FEEDBACK ON
SET VERIFY ON