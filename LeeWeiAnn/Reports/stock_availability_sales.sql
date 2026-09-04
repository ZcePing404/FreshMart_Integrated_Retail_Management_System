-- REPORT 3.1.1: STOCK AVAILABILITY IMPACT ON SALES
--
-- Purpose: separate genuinely weak demand from demand that was suppressed because the shelf
-- was empty or nearly empty. Reads OLAP only, through VW_STOCK_AVAILABILITY_SALES and
-- VW_STOCK_SHORTAGE_EPISODE (otter/Views/stock_availability_sales_view.sql must be run first).
--
-- Sections
--   1. Branch stock availability and sales impact
--   2. Products with the greatest shortage exposure and estimated lost sales
--   3. Monthly stock position against sales        -> stock level vs sales line chart
--   4. Stockout days by branch and month           -> stockout heatmap
--   5. Sales before / during / after the longest shortage episodes
--   6. Daily stock ledger for the year's longest shortage
--
-- Two denominators appear in section 1 and they are not interchangeable. The Units/Day
-- columns split the year three ways - Healthy, Low Stock (excluding stockouts) and Stockout -
-- so each is an average over its own state alone. The RM/Day Shortage column and the
-- Shortage Sales Change % beside it use the union of low stock AND stockout, because the
-- money question is what a constrained shelf-day earns however it is constrained. Low Stock
-- Days is likewise the exclusive count; add it to Stockout Days for the constrained total.
--
-- Estimated lost sales (section 2) is a MODEL, not a measured figure. For each branch x product
-- pair it takes the average units sold per healthy stock day as the baseline demand rate, applies
-- it to the days the pair spent in stockout or low stock, subtracts what actually sold on those
-- days, and prices the shortfall at that pair's own realised average selling price
-- (net sales / units) on its healthy days. Pairs with fewer than 30 healthy days in the year are
-- excluded from the estimate because the baseline would not be reliable.
--
-- Two properties of that model to be aware of when reading the printed table:
--   * The shortfall is floored at zero PER BRANCH x PRODUCT before the product roll-up. A branch
--     that outsold its own baseline while short contributes 0, never a negative offset, so the
--     product total is a deliberately conservative-direction upper estimate of lost demand.
--   * The Baseline Units/Day and Shortage Units/Day columns are product-level averages across all
--     seven branches, shown for context. They are NOT the per-pair inputs the estimate was built
--     from, so multiplying the two printed columns by the printed day counts will not reproduce
--     Est. Lost Units - shortages concentrate in the busier branches, whose own baselines are
--     higher than the chain-wide average shown.

SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET LINESIZE 190
SET PAGESIZE 100
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12

CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES

ACCEPT p_year NUMBER PROMPT 'Enter report year (2020-2026): '

-- The report year is re-read as trimmed text for the headings. ACCEPT ... NUMBER stores the
-- value padded to NUMWIDTH, so a bare '&p_year' renders as eight blanks then 2025; inside a
-- centred title that padding counts as part of the string and shoves the visible text off
-- centre. The SQL below still uses &p_year directly, where the padding is harmless.

SET FEEDBACK OFF
COLUMN yr_label NOPRINT NEW_VALUE yr_label
SELECT TO_CHAR(&p_year) AS yr_label FROM dual;
SET FEEDBACK ON


-- SECTION HEADINGS: TTITLE CENTER centres on LINESIZE, not on the table it sits above, so a
-- section with few columns left its heading stranded far to the right of its own data. Each
-- section therefore sets LINESIZE to its own rendered table width just before its TTITLE,
-- which places the heading over the table and trims the trailing blanks. Those widths are the
-- length of the printed heading rule; they follow from the COLUMN FORMAT models rather than
-- from the data, so they do not vary by report year. Re-measure a section's rule if you change
-- any of its COLUMN commands. LINESIZE is restored to 190 in the cleanup at the end.

-- SECTION 1: BRANCH STOCK AVAILABILITY AND SALES IMPACT

SET LINESIZE 178
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 1 - BRANCH AVAILABILITY AND SALES IMPACT' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN branch_id HEADING 'Branch|Code' FORMAT A6
COLUMN branch_name HEADING 'Branch' FORMAT A15
COLUMN state HEADING 'State' FORMAT A13
COLUMN product_days HEADING 'Product|Days' FORMAT 999,999
COLUMN stockout_days HEADING 'Stockout|Days' FORMAT 99,999
COLUMN low_stock_days HEADING 'Low Stock|(Not Out) Days' FORMAT 99,999
COLUMN availability_pct HEADING 'Stock|Availability %' FORMAT 990.00
COLUMN units_healthy HEADING 'Units/Day|Healthy' FORMAT 990.000 NULL '-'
COLUMN units_low HEADING 'Units/Day|Low Stock' FORMAT 990.000 NULL '-'
COLUMN units_out HEADING 'Units/Day|Stockout' FORMAT 990.000 NULL '-'
COLUMN healthy_sales_day HEADING 'RM/Day|Healthy' FORMAT 999,990.00 NULL '-'
COLUMN shortage_sales_day HEADING 'RM/Day|Shortage' FORMAT 999,990.00 NULL '-'
COLUMN sales_impact_pct HEADING 'Shortage Sales|Change %' FORMAT S990.00 NULL '-'
COLUMN total_units HEADING 'Units|Sold' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00

WITH BRANCH_SUMMARY AS
(
    SELECT
        branchID,
        branchName,
        state,
        COUNT(*)                AS product_days,
        SUM(stockout_flag)      AS stockout_days,
        SUM(low_stock_flag)     AS low_stock_days,
        ROUND(SUM(healthy_flag) / NULLIF(COUNT(*),0) * 100, 2) AS availability_pct,
        ROUND(SUM(CASE WHEN healthy_flag    = 1 THEN units_sold END)
              / NULLIF(SUM(healthy_flag),0), 3)    AS units_healthy,
        ROUND(SUM(CASE WHEN low_stock_flag  = 1 THEN units_sold END)
              / NULLIF(SUM(low_stock_flag),0), 3)  AS units_low,
        ROUND(SUM(CASE WHEN stockout_flag   = 1 THEN units_sold END)
              / NULLIF(SUM(stockout_flag),0), 3)   AS units_out,
        /* Same comparison in money: what a shelf-day earns healthy vs constrained */
        ROUND(SUM(CASE WHEN healthy_flag     = 1 THEN net_sales END)
              / NULLIF(SUM(healthy_flag),0), 2)      AS healthy_sales_day,
        ROUND(SUM(CASE WHEN constrained_flag = 1 THEN net_sales END)
              / NULLIF(SUM(constrained_flag),0), 2)  AS shortage_sales_day,
        SUM(units_sold)              AS total_units,
        ROUND(SUM(net_sales), 2)     AS net_sales
    FROM VW_STOCK_AVAILABILITY_SALES
    WHERE cal_year = &p_year
    GROUP BY branchID, branchName, state
)
SELECT
    branchID    AS branch_id,
    branchName  AS branch_name,
    state,
    product_days,
    stockout_days,
    low_stock_days,
    availability_pct,
    units_healthy,
    units_low,
    units_out,
    healthy_sales_day,
    shortage_sales_day,
    ROUND((shortage_sales_day - healthy_sales_day)
          / NULLIF(healthy_sales_day, 0) * 100, 2) AS sales_impact_pct,
    total_units,
    net_sales
FROM BRANCH_SUMMARY
ORDER BY stockout_days DESC, low_stock_days DESC, branch_id;


-- SECTION 2: SHORTAGE EXPOSURE AND ESTIMATED LOST SALES BY PRODUCT

CLEAR COLUMNS

SET LINESIZE 147
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 2 - TOP 15 PRODUCTS BY ESTIMATED LOST SALES' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN product_id HEADING 'Product|Code' FORMAT A7
COLUMN product_name HEADING 'Product' FORMAT A24
COLUMN category_name HEADING 'Category' FORMAT A20
COLUMN stockout_days HEADING 'Stockout|Days' FORMAT 99,999
COLUMN low_stock_days HEADING 'Low Stock|(Not Out) Days' FORMAT 99,999
COLUMN shortage_share_pct HEADING 'Shortage|Day Share %' FORMAT 990.00
COLUMN baseline_units HEADING 'Baseline|Units/Day' FORMAT 990.000
COLUMN actual_units HEADING 'Shortage|Units/Day' FORMAT 990.000
COLUMN units_sold HEADING 'Units Sold|(Year)' FORMAT 999,999
COLUMN lost_units HEADING 'Est. Lost|Units' FORMAT 999,990.0
COLUMN lost_sales HEADING 'Est. Lost|Sales (RM)' FORMAT 999,999,990.00

WITH PAIR_STATS AS
(
    /* Branch x product is the level the baseline has to be built at - a chain-wide average
       demand rate would invent losses for slow movers and understate them for fast ones. */
    SELECT
        branchID,
        productID,
        productName,
        categoryName,
        COUNT(*)                AS total_days,
        SUM(healthy_flag)       AS healthy_days,
        SUM(stockout_flag)      AS stockout_days,
        SUM(low_stock_flag)     AS low_stock_days,
        SUM(constrained_flag)   AS constrained_days,
        SUM(units_sold)         AS units_sold,
        SUM(CASE WHEN healthy_flag     = 1 THEN units_sold ELSE 0 END) AS healthy_units,
        SUM(CASE WHEN healthy_flag     = 1 THEN net_sales  ELSE 0 END) AS healthy_net,
        SUM(CASE WHEN constrained_flag = 1 THEN units_sold ELSE 0 END) AS constrained_units
    FROM VW_STOCK_AVAILABILITY_SALES
    WHERE cal_year = &p_year
    GROUP BY branchID, productID, productName, categoryName
),
PAIR_LOSS AS
(
    SELECT
        PS.branchID,
        PS.productID,
        PS.productName,
        PS.categoryName,
        PS.total_days,
        PS.healthy_days,
        PS.stockout_days,
        PS.low_stock_days,
        PS.constrained_days,
        PS.units_sold,
        PS.healthy_units,
        PS.constrained_units,
        CASE WHEN PS.healthy_units > 0
             THEN PS.healthy_net / PS.healthy_units
        END AS realised_unit_price,
        GREATEST(
            CASE WHEN PS.healthy_days >= 30
                 THEN PS.healthy_units / PS.healthy_days * PS.constrained_days
                      - PS.constrained_units
                 ELSE 0
            END, 0) AS lost_units
    FROM PAIR_STATS PS
),
PRODUCT_LOSS AS
(
    SELECT
        productID,
        MAX(productName)  AS productName,
        MAX(categoryName) AS categoryName,
        SUM(total_days)         AS total_days,
        SUM(healthy_days)       AS healthy_days,
        SUM(stockout_days)      AS stockout_days,
        SUM(low_stock_days)     AS low_stock_days,
        SUM(constrained_days)   AS constrained_days,
        SUM(constrained_units)  AS constrained_units,
        SUM(units_sold)         AS units_sold,
        SUM(healthy_units)      AS healthy_units,
        SUM(lost_units)                              AS lost_units,
        SUM(lost_units * NVL(realised_unit_price,0)) AS lost_sales
    FROM PAIR_LOSS
    GROUP BY productID
)
SELECT
    product_id,
    product_name,
    category_name,
    stockout_days,
    low_stock_days,
    shortage_share_pct,
    baseline_units,
    actual_units,
    units_sold,
    lost_units,
    lost_sales
FROM
(
    SELECT
        productID    AS product_id,
        productName  AS product_name,
        categoryName AS category_name,
        stockout_days,
        low_stock_days,
        ROUND(constrained_days / NULLIF(total_days,0) * 100, 2)    AS shortage_share_pct,
        ROUND(healthy_units / NULLIF(healthy_days,0), 3)           AS baseline_units,
        ROUND(constrained_units / NULLIF(constrained_days,0), 3)   AS actual_units,
        units_sold,
        ROUND(lost_units, 1)   AS lost_units,
        ROUND(lost_sales, 2)   AS lost_sales
    FROM PRODUCT_LOSS
    WHERE constrained_days > 0
    ORDER BY lost_sales DESC, stockout_days DESC, productID
)
WHERE ROWNUM <= 15
ORDER BY lost_sales DESC, stockout_days DESC, product_id;


-- SECTION 3: MONTHLY STOCK POSITION AGAINST SALES  (chart: stock level vs sales line)

CLEAR COLUMNS

SET LINESIZE 108
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 3 - MONTHLY STOCK POSITION AGAINST SALES' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN cal_month HEADING 'Month' FORMAT A9
COLUMN month_name HEADING 'Month|Name' FORMAT A11
COLUMN avg_closing_stock HEADING 'Avg Closing|Stock (Units)' FORMAT 999,990.0
COLUMN received_units HEADING 'Units|Received' FORMAT 999,999
COLUMN units_sold HEADING 'Units|Sold' FORMAT 999,999
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00
COLUMN stockout_days HEADING 'Stockout|Days' FORMAT 99,999
COLUMN low_stock_days HEADING 'Low Stock|(Not Out) Days' FORMAT 99,999
COLUMN availability_pct HEADING 'Stock|Availability %' FORMAT 990.00

SELECT
    cal_year_month AS cal_month,
    month_name,
    ROUND(AVG(closingQuantity), 1)   AS avg_closing_stock,
    SUM(receivedQuantity)            AS received_units,
    SUM(units_sold)                  AS units_sold,
    ROUND(SUM(net_sales), 2)         AS net_sales,
    SUM(stockout_flag)               AS stockout_days,
    SUM(low_stock_flag)              AS low_stock_days,
    ROUND(SUM(healthy_flag) / NULLIF(COUNT(*),0) * 100, 2) AS availability_pct
FROM VW_STOCK_AVAILABILITY_SALES
WHERE cal_year = &p_year
GROUP BY cal_year_month, month_name
ORDER BY cal_year_month;


-- SECTION 4: STOCKOUT DAYS BY BRANCH AND MONTH  (chart: stockout heatmap)

CLEAR COLUMNS

SET LINESIZE 102
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 4 - STOCKOUT DAYS BY BRANCH AND MONTH (HEATMAP SOURCE)' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN branch_id HEADING 'Branch|Code' FORMAT A6
COLUMN branch_name HEADING 'Branch' FORMAT A15
COLUMN m01 HEADING 'Jan' FORMAT 9999
COLUMN m02 HEADING 'Feb' FORMAT 9999
COLUMN m03 HEADING 'Mar' FORMAT 9999
COLUMN m04 HEADING 'Apr' FORMAT 9999
COLUMN m05 HEADING 'May' FORMAT 9999
COLUMN m06 HEADING 'Jun' FORMAT 9999
COLUMN m07 HEADING 'Jul' FORMAT 9999
COLUMN m08 HEADING 'Aug' FORMAT 9999
COLUMN m09 HEADING 'Sep' FORMAT 9999
COLUMN m10 HEADING 'Oct' FORMAT 9999
COLUMN m11 HEADING 'Nov' FORMAT 9999
COLUMN m12 HEADING 'Dec' FORMAT 9999
COLUMN year_total HEADING 'Year|Total' FORMAT 99,999

SELECT
    branchID   AS branch_id,
    branchName AS branch_name,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '01' THEN stockout_flag ELSE 0 END) AS m01,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '02' THEN stockout_flag ELSE 0 END) AS m02,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '03' THEN stockout_flag ELSE 0 END) AS m03,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '04' THEN stockout_flag ELSE 0 END) AS m04,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '05' THEN stockout_flag ELSE 0 END) AS m05,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '06' THEN stockout_flag ELSE 0 END) AS m06,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '07' THEN stockout_flag ELSE 0 END) AS m07,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '08' THEN stockout_flag ELSE 0 END) AS m08,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '09' THEN stockout_flag ELSE 0 END) AS m09,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '10' THEN stockout_flag ELSE 0 END) AS m10,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '11' THEN stockout_flag ELSE 0 END) AS m11,
    SUM(CASE WHEN SUBSTR(cal_year_month,6,2) = '12' THEN stockout_flag ELSE 0 END) AS m12,
    SUM(stockout_flag) AS year_total
FROM VW_STOCK_AVAILABILITY_SALES
WHERE cal_year = &p_year
GROUP BY branchID, branchName
ORDER BY year_total DESC, branchID;


-- SECTION 5: SALES BEFORE / DURING / AFTER THE LONGEST SHORTAGE EPISODES
-- The 14-day comparison windows are read from the unfiltered day view, so an episode starting
-- in January still gets a real "before" window from the previous December.

CLEAR COLUMNS

SET LINESIZE 141
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 5 - SALES BEFORE / DURING / AFTER THE 12 LONGEST SHORTAGES OVERLAPPING THE YEAR' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN branch_id HEADING 'Branch|Code' FORMAT A6
COLUMN product_id HEADING 'Product|Code' FORMAT A7
COLUMN product_name HEADING 'Product' FORMAT A22
COLUMN episode_start HEADING 'Shortage|Start' FORMAT A11
COLUMN episode_end HEADING 'Shortage|End' FORMAT A11
COLUMN stockout_days HEADING 'Days|Out' FORMAT 999
COLUMN units_before HEADING 'Units/Day|Before' FORMAT 990.00 NULL '-'
COLUMN units_during HEADING 'Units/Day|During' FORMAT 990.00
COLUMN units_after HEADING 'Units/Day|After' FORMAT 990.00 NULL '-'
COLUMN sales_before HEADING 'RM/Day|Before' FORMAT 99,990.00 NULL '-'
COLUMN sales_during HEADING 'RM/Day|During' FORMAT 99,990.00
COLUMN sales_after HEADING 'RM/Day|After' FORMAT 99,990.00 NULL '-'
COLUMN recovery_pct HEADING 'Recovery|% of Before' FORMAT 9,990.00 NULL '-'

WITH TOP_EPISODE AS
(
    SELECT *
    FROM
    (
        SELECT
            E.branchID,
            E.productID,
            E.productName,
            E.episode_start_date,
            E.episode_end_date,
            E.stockout_days
        FROM VW_STOCK_SHORTAGE_EPISODE E
        /* Overlap, not start year - a shortage running from December into January
           still cost the reported year its sales. */
        WHERE &p_year BETWEEN E.episode_year AND E.episode_end_year
        ORDER BY E.stockout_days DESC, E.branchID, E.productID
    )
    WHERE ROWNUM <= 12
),
EPISODE_WINDOW AS
(
    SELECT
        T.branchID,
        T.productID,
        T.productName,
        T.episode_start_date,
        T.episode_end_date,
        T.stockout_days,
        AVG(CASE WHEN V.cal_date < T.episode_start_date THEN V.units_sold END) AS units_before,
        AVG(CASE WHEN V.cal_date BETWEEN T.episode_start_date
                                     AND T.episode_end_date  THEN V.units_sold END) AS units_during,
        AVG(CASE WHEN V.cal_date > T.episode_end_date   THEN V.units_sold END) AS units_after,
        AVG(CASE WHEN V.cal_date < T.episode_start_date THEN V.net_sales END)  AS sales_before,
        AVG(CASE WHEN V.cal_date BETWEEN T.episode_start_date
                                     AND T.episode_end_date  THEN V.net_sales END)  AS sales_during,
        AVG(CASE WHEN V.cal_date > T.episode_end_date   THEN V.net_sales END)  AS sales_after
    FROM TOP_EPISODE T
    JOIN VW_STOCK_AVAILABILITY_SALES V
        ON  V.branchID  = T.branchID
        AND V.productID = T.productID
        AND V.cal_date BETWEEN T.episode_start_date - 14
                           AND T.episode_end_date   + 14
    GROUP BY
        T.branchID, T.productID, T.productName,
        T.episode_start_date, T.episode_end_date, T.stockout_days
)
SELECT
    branchID    AS branch_id,
    productID   AS product_id,
    productName AS product_name,
    TO_CHAR(episode_start_date, 'DD-MON-YYYY') AS episode_start,
    TO_CHAR(episode_end_date,   'DD-MON-YYYY') AS episode_end,
    stockout_days,
    ROUND(units_before, 2) AS units_before,
    ROUND(units_during, 2) AS units_during,
    ROUND(units_after,  2) AS units_after,
    ROUND(sales_before, 2) AS sales_before,
    ROUND(sales_during, 2) AS sales_during,
    ROUND(sales_after,  2) AS sales_after,
    ROUND(units_after / NULLIF(units_before, 0) * 100, 2) AS recovery_pct
FROM EPISODE_WINDOW
ORDER BY stockout_days DESC, branch_id, product_id;



-- SECTION 6: DAILY STOCK LEDGER FOR THE YEAR'S LONGEST SHORTAGE
-- The report's core outputs at their native grain - branch, product, date, opening, received,
-- sold and closing - shown as the day-by-day evidence behind the section 5 summary line.
-- Two "sold" measures appear side by side and they are not the same thing: Movement Sold is
-- INVENTORY_FACT.soldQuantity, every unit that left the shelf, while Sales Units is the
-- SALES_FACT quantity from COMPLETED orders only. Every other section uses the latter.

CLEAR COLUMNS

SET LINESIZE 150
TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 6 - DAILY STOCK LEDGER, LONGEST SHORTAGE OF THE YEAR (+/- 7 DAYS)' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN branch_id HEADING 'Branch|Code' FORMAT A6
COLUMN branch_name HEADING 'Branch' FORMAT A15
COLUMN product_id HEADING 'Product|Code' FORMAT A7
COLUMN product_name HEADING 'Product' FORMAT A22
COLUMN ledger_date HEADING 'Date' FORMAT A11
COLUMN opening_qty HEADING 'Opening|Qty' FORMAT 999,990
COLUMN received_qty HEADING 'Received|Qty' FORMAT 999,990
COLUMN return_in_qty HEADING 'Return|In Qty' FORMAT 999,990
COLUMN movement_sold_qty HEADING 'Movement|Sold Qty' FORMAT 999,990
COLUMN sales_units HEADING 'Sales|Units' FORMAT 999,990
COLUMN closing_qty HEADING 'Closing|Qty' FORMAT 999,990
COLUMN reorder_level HEADING 'Reorder|Level' FORMAT 999,990
COLUMN stock_state HEADING 'Stock|State' FORMAT A10
COLUMN net_sales HEADING 'Net Sales|(RM)' FORMAT 99,990.00

BREAK ON branch_id ON branch_name ON product_id ON product_name

WITH LONGEST_EPISODE AS
(
    SELECT *
    FROM
    (
        SELECT
            E.branchID,
            E.branchName,
            E.productID,
            E.productName,
            E.episode_start_date,
            E.episode_end_date
        FROM VW_STOCK_SHORTAGE_EPISODE E
        WHERE &p_year BETWEEN E.episode_year AND E.episode_end_year
        ORDER BY E.stockout_days DESC, E.branchID, E.productID
    )
    WHERE ROWNUM = 1
)
SELECT
    V.branchID    AS branch_id,
    V.branchName  AS branch_name,
    V.productID   AS product_id,
    V.productName AS product_name,
    TO_CHAR(V.cal_date, 'DD-MON-YYYY') AS ledger_date,
    V.openingQuantity        AS opening_qty,
    V.receivedQuantity       AS received_qty,
    V.returnInQuantity       AS return_in_qty,
    V.movementSoldQuantity   AS movement_sold_qty,
    V.units_sold             AS sales_units,
    V.closingQuantity        AS closing_qty,
    V.reorderLevel           AS reorder_level,
    V.stock_state,
    ROUND(V.net_sales, 2)    AS net_sales
FROM LONGEST_EPISODE L
JOIN VW_STOCK_AVAILABILITY_SALES V
    ON  V.branchID  = L.branchID
    AND V.productID = L.productID
    AND V.cal_date BETWEEN L.episode_start_date - 7
                       AND L.episode_end_date   + 7
ORDER BY V.cal_date;

-- SECTION 7: SHORTAGE EXPOSURE BY PRODUCT CATEGORY
-- Section 2 shows exposure per product. This section is the category total behind it, so the
-- commentary can say which categories carry the shortage and how much demand each one loses
-- while short. Units/Day Healthy is units sold per day on days above reorder level; Units/Day
-- Constrained is units sold per day on days at or below it.
-- Chart source: none - read alongside section 2.

CLEAR COLUMNS
SET LINESIZE 108

TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 7 - SHORTAGE EXPOSURE BY PRODUCT CATEGORY' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN category_name      HEADING 'Category'                  FORMAT A22
COLUMN product_days       HEADING 'Product|Days'              FORMAT 999,990
COLUMN stockout_days      HEADING 'Stockout|Days'             FORMAT 99,990
COLUMN low_stock_days     HEADING 'Low Stock|(Not Out) Days'  FORMAT 99,990
COLUMN constrained_days   HEADING 'Constrained|Days'          FORMAT 99,990
COLUMN constrained_pct    HEADING 'Constrained|Rate %'        FORMAT 990.00
COLUMN units_healthy      HEADING 'Units/Day|Healthy'         FORMAT 990.000
COLUMN units_constrained  HEADING 'Units/Day|Constrained'     FORMAT 990.000 NULL '-'
COLUMN demand_drop_pct    HEADING 'Demand|Drop %'             FORMAT 990.0   NULL '-'

SELECT
    V.categoryName          AS category_name,
    COUNT(*)                AS product_days,
    SUM(V.stockout_flag)    AS stockout_days,
    SUM(V.low_stock_flag)   AS low_stock_days,
    SUM(V.constrained_flag) AS constrained_days,
    ROUND(SUM(V.constrained_flag) / COUNT(*) * 100, 2) AS constrained_pct,
    ROUND(SUM(CASE WHEN V.healthy_flag = 1 THEN V.units_sold END)
          / NULLIF(SUM(V.healthy_flag), 0), 3) AS units_healthy,
    ROUND(SUM(CASE WHEN V.constrained_flag = 1 THEN V.units_sold END)
          / NULLIF(SUM(V.constrained_flag), 0), 3) AS units_constrained,
    ROUND((SUM(CASE WHEN V.constrained_flag = 1 THEN V.units_sold END)
             / NULLIF(SUM(V.constrained_flag), 0)
           - SUM(CASE WHEN V.healthy_flag = 1 THEN V.units_sold END)
             / NULLIF(SUM(V.healthy_flag), 0))
          / NULLIF(SUM(CASE WHEN V.healthy_flag = 1 THEN V.units_sold END)
                   / NULLIF(SUM(V.healthy_flag), 0), 0) * 100, 1) AS demand_drop_pct
FROM VW_STOCK_AVAILABILITY_SALES V
WHERE V.cal_year = &p_year
GROUP BY V.categoryName
ORDER BY SUM(V.constrained_flag) DESC, V.categoryName;


-- SECTION 8: SHARE OF NET SALES MADE ON CONSTRAINED SHELF-DAYS, BY MEMBERSHIP TIER
-- Answers whether shortage falls harder on one customer group than another. Joins SALES_FACT to
-- CUSTOMER_DIM for the tier effective on the order date (customer_key already carries the SCD2
-- version, so no date band is needed) and back to the day view for the stock state of that
-- branch/product/date. A narrow spread across tiers means shortage is not a segment problem.
-- Chart source: none - a small control table, read with section 7.

CLEAR COLUMNS
SET LINESIZE 68

TTITLE CENTER 'STOCK AVAILABILITY IMPACT ON SALES' SKIP 1 -
       CENTER 'SECTION 8 - SHARE OF NET SALES MADE ON CONSTRAINED' SKIP 1 -
       CENTER 'SHELF-DAYS, BY MEMBERSHIP TIER' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label' SKIP 2

COLUMN membership_tier       HEADING 'Membership|Tier'                  FORMAT A14
COLUMN tier_net_sales        HEADING 'Tier Net Sales|(RM)'              FORMAT 9,999,990.00
COLUMN constrained_sales     HEADING 'Of Which on|Constrained Days (RM)' FORMAT 999,990.00
COLUMN constrained_share_pct HEADING 'Constrained|Share of Tier %'      FORMAT 990.00

SELECT
    NVL(CD.membershipTier, 'NON_MEMBER') AS membership_tier,
    ROUND(SUM(SF.netSalesAmount), 2)     AS tier_net_sales,
    ROUND(SUM(CASE WHEN V.constrained_flag = 1
                   THEN SF.netSalesAmount ELSE 0 END), 2) AS constrained_sales,
    ROUND(SUM(CASE WHEN V.constrained_flag = 1
                   THEN SF.netSalesAmount ELSE 0 END)
          / NULLIF(SUM(SF.netSalesAmount), 0) * 100, 2)   AS constrained_share_pct
FROM SALES_FACT SF
JOIN DATE_DIM     D  ON SF.date_key     = D.date_key
JOIN CUSTOMER_DIM CD ON SF.customer_key = CD.customer_key
JOIN BRANCH_DIM   B  ON SF.branch_key   = B.branch_key
JOIN PRODUCT_DIM  P  ON SF.product_key  = P.product_key
LEFT JOIN VW_STOCK_AVAILABILITY_SALES V
       ON  V.cal_date  = D.cal_date
       AND V.branchID  = B.branchID
       AND V.productID = P.productID
WHERE D.cal_year = &p_year
GROUP BY NVL(CD.membershipTier, 'NON_MEMBER')
ORDER BY constrained_share_pct DESC;

PROMPT
PROMPT ============================================================
PROMPT END OF REPORT - STOCK AVAILABILITY IMPACT ON SALES
PROMPT ============================================================
TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
SET LINESIZE 190
UNDEFINE p_year
UNDEFINE yr_label
