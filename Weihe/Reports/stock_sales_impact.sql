-- REPORT: STOCK AVAILABILITY IMPACT ON SALES

SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET LINESIZE 160
SET PAGESIZE 60
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12

COLUMN available_product_id HEADING 'Product|ID' FORMAT A8
COLUMN available_product_name HEADING 'Product Name' FORMAT A30

SELECT
    productID AS available_product_id,
    MAX(productName) AS available_product_name
FROM PRODUCT_DIM
GROUP BY productID
ORDER BY productID;



ACCEPT p_product_id CHAR PROMPT 'Enter Product ID: '
ACCEPT p_year NUMBER PROMPT 'Enter report year (2020-2026): '



TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES REPORT' SKIP 1 -
       CENTER 'PRODUCT ID: &p_product_id  YEAR: &p_year' SKIP 2



COLUMN branch_name HEADING 'Branch' FORMAT A18
COLUMN normal_days HEADING 'Normal|Days' FORMAT 9999
COLUMN low_stock_days HEADING 'Low Stock|Days' FORMAT 9999
COLUMN stockout_days HEADING 'Stockout|Days' FORMAT 9999
COLUMN avg_normal_units HEADING 'Avg Units/Day|Normal' FORMAT 999,990.00
COLUMN avg_low_units HEADING 'Avg Units/Day|Low Stock' FORMAT 999,990.00
COLUMN avg_stockout_units HEADING 'Avg Units/Day|Stockout' FORMAT 999,990.00
COLUMN sales_impact_pct HEADING 'Stockout Sales|Impact %' FORMAT S990.00

WITH DAILY_SALES AS
(
    SELECT
        date_key,
        branch_key,
        product_key,
        SUM(quantitySold) AS sales_units
    FROM SALES_FACT
    GROUP BY
        date_key,
        branch_key,
        product_key
),
DAILY_STATUS AS
(
    SELECT
        DD.cal_date,
        BD.branchName AS branch_name,
        PD.productID,
        INV.openingQuantity,
        INV.receivedQuantity,
        INV.returnInQuantity,
        INV.closingQuantity,
        INV.reorderLevel,
        NVL(DS.sales_units, 0) AS sales_units,
        CASE
            WHEN INV.openingQuantity
                 + INV.receivedQuantity
                 + INV.returnInQuantity = 0
            THEN 'STOCKOUT'
            WHEN INV.openingQuantity
                 + INV.receivedQuantity
                 + INV.returnInQuantity <= INV.reorderLevel
            THEN 'LOW STOCK'
            ELSE 'NORMAL'
        END AS stock_status
    FROM INVENTORY_FACT INV
    JOIN DATE_DIM DD ON INV.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON INV.branch_key = BD.branch_key
    JOIN PRODUCT_DIM PD ON INV.product_key = PD.product_key
    LEFT JOIN DAILY_SALES DS ON INV.date_key = DS.date_key
       AND INV.branch_key = DS.branch_key
       AND INV.product_key = DS.product_key
    WHERE DD.cal_year = &p_year
      AND UPPER(PD.productID) = UPPER('&p_product_id')
),


BRANCH_METRICS AS
(
    SELECT
        branch_name,
        SUM(CASE
            WHEN stock_status = 'NORMAL' THEN 1
            ELSE 0
        END) AS normal_days,
        SUM(CASE
            WHEN stock_status = 'LOW STOCK' THEN 1
            ELSE 0
        END) AS low_stock_days,
        SUM(CASE
            WHEN stock_status = 'STOCKOUT' THEN 1
            ELSE 0
        END) AS stockout_days,
        ROUND(AVG(CASE
            WHEN stock_status = 'NORMAL'
            THEN sales_units
        END), 2) AS avg_normal_units,
        ROUND(AVG(CASE
            WHEN stock_status = 'LOW STOCK'
            THEN sales_units
        END), 2) AS avg_low_units,
        ROUND(AVG(CASE
            WHEN stock_status = 'STOCKOUT'
            THEN sales_units
        END), 2) AS avg_stockout_units
    FROM DAILY_STATUS
    GROUP BY branch_name
)
SELECT
    branch_name,
    normal_days,
    low_stock_days,
    stockout_days,
    avg_normal_units,
    avg_low_units,
    avg_stockout_units,
    CASE
        WHEN stockout_days = 0
             OR avg_normal_units IS NULL
             OR avg_normal_units = 0
        THEN NULL
        ELSE ROUND((avg_stockout_units - avg_normal_units) / avg_normal_units * 100, 2)
    END AS sales_impact_pct
FROM BRANCH_METRICS
ORDER BY
    stockout_days DESC,
    low_stock_days DESC,
    branch_name;



TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_product_id
UNDEFINE p_year