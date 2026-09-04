-- VIEWS FOR SECTION 3.1.1: STOCK AVAILABILITY IMPACT ON SALES
--
-- Two views, both OLAP-only:
--   VW_STOCK_AVAILABILITY_SALES  - one row per branch x product x day. Joins the daily
--                                  INVENTORY_FACT snapshot to same-grain SALES_FACT totals
--                                  so demand can be read against the stock position that day.
--   VW_STOCK_SHORTAGE_EPISODE    - one row per uninterrupted run of stockout days for a
--                                  branch x product, used for the before/during/after analysis.
--                                  episode_year / episode_end_year let a report pick up an
--                                  episode that runs across a year boundary.
--
-- Stock state uses the standard thresholds, but as THREE MUTUALLY EXCLUSIVE states so that
-- per-state averages cannot double-count a day:
--   stockout_flag    closingQuantity = 0
--   low_stock_flag   closingQuantity <= reorderLevel AND closingQuantity > 0
--   healthy_flag     closingQuantity > reorderLevel
-- The standard definition of low stock, `closingQuantity <= reorderLevel`, taken literally
-- includes stockout days. That union is carried by constrained_flag, not by
-- low_stock_flag - so constrained_flag is the column to use for a shortage total, and
-- stockout_flag + low_stock_flag + healthy_flag always sums to the day count.
-- INVENTORY_FACT.product_key is already the PRODUCT_DIM version effective on that date, so the
-- dimension join needs no date band. Grouping is always on productID, never product_key, because
-- one product spans several SCD2 versions.

SET SQLBLANKLINES ON

CREATE OR REPLACE VIEW VW_STOCK_AVAILABILITY_SALES AS
SELECT
    DD.cal_date,
    DD.cal_year,
    DD.cal_year_month,
    DD.cal_quarter,
    DD.cal_year_quarter,
    DD.month_name,
    DD.holiday_ind,
    DD.weekday_ind,

    BD.branchID,
    BD.branchName,
    BD.city,
    BD.state,

    PD.productID,
    PD.productName,
    PD.categoryID,
    PD.categoryName,
    PD.unitMeasure,

    /* Daily stock position */
    INV.openingQuantity,
    INV.receivedQuantity,
    INV.returnInQuantity,
    INV.soldQuantity          AS movementSoldQuantity,
    INV.closingQuantity,
    INV.reorderLevel,
    INV.reorderQuantity,

    /* Same-day demand actually captured as COMPLETED sales */
    NVL(SD.units_sold, 0)    AS units_sold,
    NVL(SD.gross_sales, 0)   AS gross_sales,
    NVL(SD.net_sales, 0)     AS net_sales,
    NVL(SD.gross_profit, 0)  AS gross_profit,
    NVL(SD.order_lines, 0)   AS order_lines,

    CASE
        WHEN INV.closingQuantity = 0                    THEN 'STOCKOUT'
        WHEN INV.closingQuantity <= INV.reorderLevel     THEN 'LOW_STOCK'
        ELSE 'HEALTHY'
    END AS stock_state,

    CASE WHEN INV.closingQuantity = 0 THEN 1 ELSE 0 END AS stockout_flag,
    CASE WHEN INV.closingQuantity > 0
              AND INV.closingQuantity <= INV.reorderLevel THEN 1 ELSE 0 END AS low_stock_flag,
    CASE WHEN INV.closingQuantity > INV.reorderLevel THEN 1 ELSE 0 END AS healthy_flag,
    /* closingQuantity = 0 always satisfies <= reorderLevel, so this covers both shortage states */
    CASE WHEN INV.closingQuantity <= INV.reorderLevel THEN 1 ELSE 0 END AS constrained_flag
FROM INVENTORY_FACT INV
JOIN DATE_DIM DD    ON DD.date_key   = INV.date_key
JOIN BRANCH_DIM BD  ON BD.branch_key = INV.branch_key
JOIN PRODUCT_DIM PD ON PD.product_key = INV.product_key
LEFT JOIN
(
    /* Pre-aggregated to the inventory grain so the day snapshot cannot fan out */
    SELECT
        date_key,
        branch_key,
        product_key,
        SUM(quantitySold)      AS units_sold,
        SUM(grossSalesAmount)  AS gross_sales,
        SUM(netSalesAmount)    AS net_sales,
        SUM(grossProfitAmount) AS gross_profit,
        COUNT(*)               AS order_lines
    FROM SALES_FACT
    GROUP BY date_key, branch_key, product_key
) SD
    ON  SD.date_key    = INV.date_key
    AND SD.branch_key  = INV.branch_key
    AND SD.product_key = INV.product_key;



-- Shortage episodes: consecutive stockout days collapsed into one row.
-- Gap-and-islands - subtracting a dense row number from the date makes every run of
-- consecutive days share one constant island key. Partitioned on productID so an SCD2
-- price change in the middle of a shortage does not split one episode into two.

CREATE OR REPLACE VIEW VW_STOCK_SHORTAGE_EPISODE AS
SELECT
    branchID,
    MAX(branchName)   AS branchName,
    MAX(city)         AS city,
    MAX(state)        AS state,
    productID,
    MAX(productName)  AS productName,
    MAX(categoryName) AS categoryName,
    MIN(cal_date)     AS episode_start_date,
    MAX(cal_date)     AS episode_end_date,
    COUNT(*)          AS stockout_days,
    EXTRACT(YEAR FROM MIN(cal_date))   AS episode_year,
    EXTRACT(YEAR FROM MAX(cal_date))   AS episode_end_year,
    TO_CHAR(MIN(cal_date), 'YYYY-MM')  AS episode_start_month
FROM
(
    SELECT
        BD.branchID,
        BD.branchName,
        BD.city,
        BD.state,
        PD.productID,
        PD.productName,
        PD.categoryName,
        DD.cal_date,
        DD.cal_date - ROW_NUMBER() OVER (
            PARTITION BY BD.branchID, PD.productID
            ORDER BY DD.cal_date
        ) AS island_grp
    FROM INVENTORY_FACT INV
    JOIN DATE_DIM DD    ON DD.date_key    = INV.date_key
    JOIN BRANCH_DIM BD  ON BD.branch_key  = INV.branch_key
    JOIN PRODUCT_DIM PD ON PD.product_key = INV.product_key
    WHERE INV.closingQuantity = 0
)
GROUP BY branchID, productID, island_grp;
