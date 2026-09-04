-- REPORT 3.1.2: SUPPLIER PERFORMANCE AND PROCUREMENT COST
--
-- Purpose: rank suppliers on the combination of cost, fulfilment and lead time, and locate when
-- and where any one of the three deteriorates. Reads OLAP only, through
-- VW_SUPPLIER_PROCUREMENT_DETAIL and VW_SUPPLIER_YEAR_PERFORMANCE
-- (otter/Views/supplier_performance_view.sql must be run first).
--
-- Sections
--   1. Supplier scorecard for the report year          -> cost vs fill-rate comparison chart
--   2. Cost movement against the prior year
--   3. Lead time, fill rate and cost index by year     -> lead-time trend chart
--   4. Quarterly deterioration detector
--   5. Branch exposure to supplier shortfall
--   6. Cost premium drill-down by supplier and product
--   7. Dual-sourced lines and the reallocation opportunity
--
-- THE COST INDEX, AND WHY EVERY COST COMPARISON HERE IS INDEXED.
-- Suppliers specialise by category, so a plain average unit purchase cost compares different
-- shopping baskets: SUP04 looks cheapest on a raw average purely because it sells cheaper goods.
-- Cost Index fixes that. For each product it takes the chain-wide quantity-weighted cost paid to
-- ALL suppliers in the same period as the benchmark, then expresses each supplier's own spend on
-- the same products as a percentage of what that basket would have cost at benchmark prices:
--
--     cost_index = SUM(qty * supplier_cost) / SUM(qty * benchmark_cost) * 100
--
-- 100 means the supplier charges exactly the chain average for the goods it actually supplies.
-- Above 100 is a premium, below 100 a discount, and the two are comparable across suppliers
-- whatever they sell. A product supplied by only one supplier contributes benchmark = its own
-- cost and therefore cannot register a premium - by construction, not by oversight.
--
-- The benchmark is computed inside each section, at that section's own period grain:
-- (productID, year) in sections 1, 3 and 6; (productID, quarter) in section 4. Those grains
-- do not roll up into one another, which is why the benchmark is not a column of the view.
-- Because the benchmark window differs, a supplier's Cost Index in section 1 (that year alone)
-- and in section 3 (each year in turn) are different numbers, and neither equals an index taken
-- over the whole history. Always quote the index together with the period it was measured over.
--
-- Section 2 is the exception: it builds no chain benchmark at all. It compares each supplier
-- against its OWN prior year, so its basket figure answers "did this supplier raise its prices"
-- rather than "is this supplier expensive relative to the others".
--
-- WHY SECTION 2 PRINTS TWO COST MOVEMENTS. The naive columns are the year-on-year change in the
-- quantity-weighted average cost over everything the supplier sold. The basket column restricts
-- both years to the products the supplier sold in BOTH, weighted on current-year quantity, so a
-- change of product mix cannot masquerade as a price change. They disagree, and the disagreement
-- is the point: a supplier that shifts toward cheaper lines can post a falling naive average
-- while raising the price of every individual item. The basket figure is the one to act on.
--
-- Fill rate is quantityReceived / quantityOrdered. Cancelled order
-- lines are excluded from every performance measure - they were never fulfilment attempts - but
-- section 1 counts the cancelled purchase orders separately, because a supplier whose orders get
-- cancelled is itself a reliability signal.
--
-- Lead time is received date minus order date. ExpectedDeliveryDate does not exist in the
-- warehouse, so this report cannot and does not claim an on-time-delivery percentage: a long
-- lead time here means slow, not late against a promise.
--
-- Ordered Value and Received Value are different questions and both are shown. Ordered Value
-- (quantityOrdered * unitPurchaseCost) is what was committed; Received Value is what was
-- actually delivered and payable. They diverge exactly by the fill-rate shortfall.
--
-- Every section header prints the real first and last order date in its window, so a partial
-- year - 2026 ends 2026-05-31 - is visible on the page rather than being mistaken for a
-- collapse in volume. For 2020 there is no prior year, and the year-on-year columns print '-'.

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

-- Real date windows for the section headers. Selected FROM dual with scalar subqueries so that
-- a year with no purchase activity still returns exactly one row - a zero-row query here would
-- leave the substitution variable undefined and make SQL*Plus prompt for it mid-report.

-- The report year is re-read as trimmed text for the headings. ACCEPT ... NUMBER stores the
-- value padded to NUMWIDTH, so a bare '&p_year' renders as eight blanks then 2025; inside a
-- centred title that padding counts as part of the string and shoves the visible text off
-- centre. The SQL below still uses &p_year directly, where the padding is harmless.

SET FEEDBACK OFF
COLUMN yr_label NOPRINT NEW_VALUE yr_label
COLUMN yr_from  NOPRINT NEW_VALUE yr_from
COLUMN yr_to    NOPRINT NEW_VALUE yr_to
COLUMN two_from NOPRINT NEW_VALUE two_from
COLUMN two_to   NOPRINT NEW_VALUE two_to
COLUMN all_from NOPRINT NEW_VALUE all_from
COLUMN all_to   NOPRINT NEW_VALUE all_to

SELECT
    TO_CHAR(&p_year) AS yr_label,
    NVL(TO_CHAR((SELECT MIN(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL
                  WHERE order_year = &p_year), 'DD-MON-YYYY'), 'no data')       AS yr_from,
    NVL(TO_CHAR((SELECT MAX(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL
                  WHERE order_year = &p_year), 'DD-MON-YYYY'), 'no data')       AS yr_to,
    NVL(TO_CHAR((SELECT MIN(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL
                  WHERE order_year IN (&p_year - 1, &p_year)), 'DD-MON-YYYY'), 'no data') AS two_from,
    NVL(TO_CHAR((SELECT MAX(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL
                  WHERE order_year IN (&p_year - 1, &p_year)), 'DD-MON-YYYY'), 'no data') AS two_to,
    NVL(TO_CHAR((SELECT MIN(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL), 'DD-MON-YYYY'), 'no data') AS all_from,
    NVL(TO_CHAR((SELECT MAX(order_date) FROM VW_SUPPLIER_PROCUREMENT_DETAIL), 'DD-MON-YYYY'), 'no data') AS all_to
FROM dual;
SET FEEDBACK ON


-- SECTION HEADINGS: TTITLE CENTER centres on LINESIZE, not on the table it sits above, so a
-- section with few columns left its heading stranded far to the right of its own data. Each
-- section therefore sets LINESIZE to its own rendered table width just before its TTITLE,
-- which places the heading over the table and trims the trailing blanks. Those widths are the
-- length of the printed heading rule; they follow from the COLUMN FORMAT models rather than
-- from the data, so they do not vary by report year. Re-measure a section's rule if you change
-- any of its COLUMN commands. LINESIZE is restored to 190 in the cleanup at the end.

-- SECTION 1: SUPPLIER SCORECARD
-- The report's core outputs at supplier grain, plus the like-for-like Cost Index and each
-- supplier's share of chain procurement. Chart source: cost index (or RM/unit) against fill
-- rate, one point per supplier, sized by received value.

CLEAR COLUMNS

SET LINESIZE 163
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 1 - SUPPLIER SCORECARD' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS &yr_from TO &yr_to)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 99,990
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN qty_received HEADING 'Quantity|Received' FORMAT 9,999,990
COLUMN fill_rate_pct HEADING 'Fill|Rate %' FORMAT 990.00
COLUMN avg_unit_cost HEADING 'Avg Cost|(RM/unit)' FORMAT 990.0000
COLUMN wavg_unit_cost HEADING 'Wtd Cost|(RM/unit)' FORMAT 990.0000
COLUMN cost_index HEADING 'Cost|Index' FORMAT 990.00 NULL '-'
COLUMN ordered_value HEADING 'Ordered|Value (RM)' FORMAT 99,999,990.00
COLUMN received_value HEADING 'Received|Value (RM)' FORMAT 99,999,990.00
COLUMN value_share_pct HEADING 'Share of|Spend %' FORMAT 990.00
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00 NULL '-'
COLUMN cancelled_pos HEADING 'Cancelled|Orders' FORMAT 9,990

WITH YEAR_LINES AS
(
    SELECT supplierID, productID, quantityOrdered, unitPurchaseCost
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus <> 'CANCELLED'
),
BENCHMARK AS
(
    /* Chain-wide weighted cost per product for the year - the like-for-like yardstick */
    SELECT productID,
           SUM(quantityOrdered * unitPurchaseCost)
           / NULLIF(SUM(quantityOrdered), 0) AS bench_cost
    FROM YEAR_LINES
    GROUP BY productID
),
COST_IDX AS
(
    SELECT L.supplierID,
           SUM(L.quantityOrdered * L.unitPurchaseCost)
           / NULLIF(SUM(L.quantityOrdered * B.bench_cost), 0) * 100 AS cost_index
    FROM YEAR_LINES L
    JOIN BENCHMARK B ON B.productID = L.productID
    GROUP BY L.supplierID
),
CANCELLED AS
(
    SELECT supplierID, COUNT(DISTINCT purchaseOrderID) AS cancelled_pos
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus = 'CANCELLED'
    GROUP BY supplierID
)
SELECT
    S.supplierID    AS supplier_id,
    S.supplierName  AS supplier_name,
    S.purchase_orders,
    S.qty_ordered,
    S.qty_received,
    S.fill_rate_pct,
    S.avg_unit_cost,
    S.wavg_unit_cost,
    ROUND(I.cost_index, 2) AS cost_index,
    S.ordered_value,
    S.received_value,
    ROUND(S.received_value
          / NULLIF(SUM(S.received_value) OVER (), 0) * 100, 2) AS value_share_pct,
    S.avg_lead_time_days,
    NVL(C.cancelled_pos, 0) AS cancelled_pos
FROM VW_SUPPLIER_YEAR_PERFORMANCE S
LEFT JOIN COST_IDX  I ON I.supplierID = S.supplierID
LEFT JOIN CANCELLED C ON C.supplierID = S.supplierID
WHERE S.order_year = &p_year
ORDER BY S.received_value DESC, S.supplierID;


-- SECTION 2: COST MOVEMENT AGAINST THE PRIOR YEAR
-- Naive vs fixed-basket year-on-year cost change. Where the two disagree, the basket figure is
-- the real price movement and the naive figure is product mix. Common Products is the size of
-- the basket the comparison rests on - a small count means a thin comparison, read it with care.

CLEAR COLUMNS

SET LINESIZE 113
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 2 - COST MOVEMENT AGAINST PRIOR YEAR' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS &two_from TO &two_to)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN naive_prv HEADING 'Wtd Cost|Prior Yr' FORMAT 990.0000 NULL '-'
COLUMN naive_cur HEADING 'Wtd Cost|This Yr' FORMAT 990.0000
COLUMN naive_yoy_pct HEADING 'Naive|YoY %' FORMAT S990.00 NULL '-'
COLUMN basket_yoy_pct HEADING 'Basket|YoY %' FORMAT S990.00 NULL '-'
COLUMN common_products HEADING 'Common|Products' FORMAT 990 NULL '-'
COLUMN qty_prv HEADING 'Quantity|Prior Yr' FORMAT 9,999,990 NULL '-'
COLUMN qty_cur HEADING 'Quantity|This Yr' FORMAT 9,999,990
COLUMN qty_change_pct HEADING 'Volume|Change %' FORMAT S990.00 NULL '-'

WITH TWO_YEAR AS
(
    SELECT supplierID, supplierName, productID, order_year,
           quantityOrdered AS qty, unitPurchaseCost AS cost
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year IN (&p_year - 1, &p_year)
      AND purchaseStatus <> 'CANCELLED'
),
SUPP_PROD AS
(
    /* Weighted cost per supplier x product x year - the unit of the fixed basket */
    SELECT supplierID, productID, order_year,
           SUM(qty)                            AS qty,
           SUM(qty * cost) / NULLIF(SUM(qty), 0) AS wcost
    FROM TWO_YEAR
    GROUP BY supplierID, productID, order_year
),
BASKET AS
(
    /* Only products the supplier sold in BOTH years, weighted on current-year quantity */
    SELECT C.supplierID,
           SUM(C.qty * C.wcost)
           / NULLIF(SUM(C.qty * P.wcost), 0) * 100 - 100 AS basket_yoy_pct,
           COUNT(*)                                     AS common_products
    FROM        SUPP_PROD C
    JOIN        SUPP_PROD P ON P.supplierID = C.supplierID
                           AND P.productID  = C.productID
                           AND P.order_year = &p_year - 1
    WHERE C.order_year = &p_year
    GROUP BY C.supplierID
),
NAIVE AS
(
    SELECT supplierID,
           MAX(supplierName) AS supplierName,
           SUM(CASE WHEN order_year = &p_year     THEN qty END)          AS qty_cur,
           SUM(CASE WHEN order_year = &p_year - 1 THEN qty END)          AS qty_prv,
           SUM(CASE WHEN order_year = &p_year     THEN qty * cost END)
           / NULLIF(SUM(CASE WHEN order_year = &p_year     THEN qty END), 0) AS naive_cur,
           SUM(CASE WHEN order_year = &p_year - 1 THEN qty * cost END)
           / NULLIF(SUM(CASE WHEN order_year = &p_year - 1 THEN qty END), 0) AS naive_prv
    FROM TWO_YEAR
    GROUP BY supplierID
)
SELECT
    N.supplierID   AS supplier_id,
    N.supplierName AS supplier_name,
    ROUND(N.naive_prv, 4) AS naive_prv,
    ROUND(N.naive_cur, 4) AS naive_cur,
    ROUND((N.naive_cur / NULLIF(N.naive_prv, 0) - 1) * 100, 2) AS naive_yoy_pct,
    ROUND(B.basket_yoy_pct, 2) AS basket_yoy_pct,
    B.common_products,
    N.qty_prv,
    N.qty_cur,
    ROUND((N.qty_cur / NULLIF(N.qty_prv, 0) - 1) * 100, 2) AS qty_change_pct
FROM NAIVE N
LEFT JOIN BASKET B ON B.supplierID = N.supplierID
WHERE N.qty_cur IS NOT NULL
ORDER BY B.basket_yoy_pct DESC NULLS LAST, N.supplierID;


-- SECTION 3: LEAD TIME, FILL RATE AND COST INDEX BY YEAR
-- Deliberately NOT filtered to &p_year. A trend needs more than one point, and the report's
-- required visual is a lead-time trend, so this section covers the full loaded history and the
-- report year is read as one row within it. Chart source: one line per supplier, year on the
-- x-axis, average lead time on the y-axis.

CLEAR COLUMNS
CLEAR BREAKS

SET LINESIZE 122
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 3 - LEAD TIME, FILL RATE AND COST INDEX BY YEAR (FULL HISTORY)' SKIP 1 -
       CENTER 'ALL ORDERS &all_from TO &all_to   (REPORT YEAR &yr_label SHOWN IN CONTEXT)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN order_year HEADING 'Year' FORMAT 9999
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 99,990
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN fill_rate_pct HEADING 'Fill|Rate %' FORMAT 990.00
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00 NULL '-'
COLUMN max_lead_time_days HEADING 'Max Lead|Time Days' FORMAT 9,990 NULL '-'
COLUMN wavg_unit_cost HEADING 'Wtd Cost|(RM/unit)' FORMAT 990.0000
COLUMN cost_index HEADING 'Cost|Index' FORMAT 990.00 NULL '-'
COLUMN full_line_pct HEADING 'Lines Filled|In Full %' FORMAT 990.00

BREAK ON supplier_id ON supplier_name SKIP 1

WITH ALL_LINES AS
(
    SELECT supplierID, productID, order_year,
           quantityOrdered AS qty, unitPurchaseCost AS cost
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE purchaseStatus <> 'CANCELLED'
),
BENCHMARK AS
(
    SELECT productID, order_year,
           SUM(qty * cost) / NULLIF(SUM(qty), 0) AS bench_cost
    FROM ALL_LINES
    GROUP BY productID, order_year
),
COST_IDX AS
(
    SELECT L.supplierID, L.order_year,
           SUM(L.qty * L.cost)
           / NULLIF(SUM(L.qty * B.bench_cost), 0) * 100 AS cost_index
    FROM ALL_LINES L
    JOIN BENCHMARK B ON B.productID  = L.productID
                    AND B.order_year = L.order_year
    GROUP BY L.supplierID, L.order_year
)
SELECT
    S.supplierID   AS supplier_id,
    S.supplierName AS supplier_name,
    S.order_year,
    S.purchase_orders,
    S.qty_ordered,
    S.fill_rate_pct,
    S.avg_lead_time_days,
    S.max_lead_time_days,
    S.wavg_unit_cost,
    ROUND(I.cost_index, 2) AS cost_index,
    S.full_line_pct
FROM VW_SUPPLIER_YEAR_PERFORMANCE S
LEFT JOIN COST_IDX I ON I.supplierID = S.supplierID
                    AND I.order_year = S.order_year
ORDER BY S.supplierID, S.order_year;


-- SECTION 4: QUARTERLY DETERIORATION DETECTOR
-- Eight quarters - the prior year and the report year - with the quarter-on-quarter change in
-- each measure beside it. Annual figures average a bad quarter away; this is the grain at which
-- a supplier problem is actually visible and datable. The delta columns are blank on each
-- supplier's first quarter because there is nothing before it to compare against.
-- The benchmark here is per product per QUARTER, so Cost Index is relative to what the chain
-- paid for the same goods in the same quarter.

CLEAR COLUMNS
CLEAR BREAKS

SET LINESIZE 125
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 4 - QUARTERLY DETERIORATION DETECTOR' SKIP 1 -
       CENTER 'QUARTERS OF &yr_label AND THE YEAR BEFORE   (ORDERS &two_from TO &two_to)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN order_quarter HEADING 'Quarter' FORMAT A9
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 99,990
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN fill_rate_pct HEADING 'Fill|Rate %' FORMAT 990.00
COLUMN fill_delta HEADING 'Fill Rate|Chg (pts)' FORMAT S990.00 NULL '-'
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00 NULL '-'
COLUMN lead_delta HEADING 'Lead Time|Chg (days)' FORMAT S990.00 NULL '-'
COLUMN cost_index HEADING 'Cost|Index' FORMAT 990.00 NULL '-'
COLUMN index_delta HEADING 'Cost Index|Chg (pts)' FORMAT S990.00 NULL '-'

BREAK ON supplier_id ON supplier_name SKIP 1

WITH Q_LINES AS
(
    SELECT supplierID, supplierName, productID, order_year_quarter, purchaseOrderID,
           quantityOrdered AS qty, quantityReceived AS qty_rec,
           unitPurchaseCost AS cost, leadTimeDays AS lead_days
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year IN (&p_year - 1, &p_year)
      AND purchaseStatus <> 'CANCELLED'
),
BENCHMARK AS
(
    SELECT productID, order_year_quarter,
           SUM(qty * cost) / NULLIF(SUM(qty), 0) AS bench_cost
    FROM Q_LINES
    GROUP BY productID, order_year_quarter
),
QUARTERLY AS
(
    SELECT
        L.supplierID,
        MAX(L.supplierName) AS supplierName,
        L.order_year_quarter,
        COUNT(DISTINCT L.purchaseOrderID) AS purchase_orders,
        SUM(L.qty)                        AS qty_ordered,
        ROUND(SUM(L.qty_rec) / NULLIF(SUM(L.qty), 0) * 100, 2) AS fill_rate_pct,
        ROUND(AVG(L.lead_days), 2)                             AS avg_lead_time_days,
        ROUND(SUM(L.qty * L.cost)
              / NULLIF(SUM(L.qty * B.bench_cost), 0) * 100, 2)  AS cost_index
    FROM Q_LINES L
    JOIN BENCHMARK B ON B.productID          = L.productID
                    AND B.order_year_quarter = L.order_year_quarter
    GROUP BY L.supplierID, L.order_year_quarter
)
SELECT
    supplierID   AS supplier_id,
    supplierName AS supplier_name,
    order_year_quarter AS order_quarter,
    purchase_orders,
    qty_ordered,
    fill_rate_pct,
    ROUND(fill_rate_pct - LAG(fill_rate_pct)
          OVER (PARTITION BY supplierID ORDER BY order_year_quarter), 2) AS fill_delta,
    avg_lead_time_days,
    ROUND(avg_lead_time_days - LAG(avg_lead_time_days)
          OVER (PARTITION BY supplierID ORDER BY order_year_quarter), 2) AS lead_delta,
    cost_index,
    ROUND(cost_index - LAG(cost_index)
          OVER (PARTITION BY supplierID ORDER BY order_year_quarter), 2) AS index_delta
FROM QUARTERLY
ORDER BY supplierID, order_year_quarter;


-- SECTION 5: BRANCH EXPOSURE TO SUPPLIER SHORTFALL
-- Where the fulfilment gap actually lands. Shortfall Units is quantity ordered minus quantity
-- received, so it is the physical stock a branch expected and did not get. Branch Share is that
-- supplier's percentage of the branch's own received procurement value - a poor supplier with a
-- large share is a concentration risk, a poor supplier with a small share is an annoyance.

CLEAR COLUMNS
CLEAR BREAKS

SET LINESIZE 151
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 5 - TOP 15 BRANCH / SUPPLIER PAIRS BY SHORTFALL' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS &yr_from TO &yr_to)' SKIP 2

COLUMN branch_id HEADING 'Branch|Code' FORMAT A6
COLUMN branch_name HEADING 'Branch' FORMAT A16
COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN purchase_orders HEADING 'Purchase|Orders' FORMAT 99,990
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN qty_received HEADING 'Quantity|Received' FORMAT 9,999,990
COLUMN shortfall_units HEADING 'Shortfall|Units' FORMAT 9,999,990
COLUMN fill_rate_pct HEADING 'Fill|Rate %' FORMAT 990.00
COLUMN avg_lead_time_days HEADING 'Avg Lead|Time Days' FORMAT 990.00 NULL '-'
COLUMN received_value HEADING 'Received|Value (RM)' FORMAT 9,999,990.00
COLUMN branch_share_pct HEADING 'Share of Branch|Procurement %' FORMAT 990.00

SELECT
    branch_id, branch_name, supplier_id, supplier_name, purchase_orders,
    qty_ordered, qty_received, shortfall_units, fill_rate_pct,
    avg_lead_time_days, received_value, branch_share_pct
FROM
(
    SELECT
        branch_id, branch_name, supplier_id, supplier_name, purchase_orders,
        qty_ordered, qty_received, shortfall_units, fill_rate_pct,
        avg_lead_time_days, received_value, branch_share_pct
    FROM
    (
        SELECT
            branchID   AS branch_id,
            branchName AS branch_name,
            supplierID   AS supplier_id,
            supplierName AS supplier_name,
            COUNT(DISTINCT purchaseOrderID) AS purchase_orders,
            SUM(quantityOrdered)            AS qty_ordered,
            SUM(quantityReceived)           AS qty_received,
            SUM(shortfall_quantity)         AS shortfall_units,
            ROUND(SUM(quantityReceived)
                  / NULLIF(SUM(quantityOrdered), 0) * 100, 2) AS fill_rate_pct,
            ROUND(AVG(leadTimeDays), 2)                       AS avg_lead_time_days,
            ROUND(SUM(received_purchase_value), 2)            AS received_value,
            ROUND(SUM(received_purchase_value)
                  / NULLIF(SUM(SUM(received_purchase_value))
                           OVER (PARTITION BY branchID), 0) * 100, 2) AS branch_share_pct
        FROM VW_SUPPLIER_PROCUREMENT_DETAIL
        WHERE order_year = &p_year
          AND purchaseStatus <> 'CANCELLED'
        GROUP BY branchID, branchName, supplierID, supplierName
    )
    ORDER BY shortfall_units DESC, fill_rate_pct ASC
)
WHERE ROWNUM <= 15
ORDER BY shortfall_units DESC, fill_rate_pct ASC;


-- SECTION 6: COST PREMIUM DRILL-DOWN
-- The money value of the price gap, line by line. Premium RM is what this supplier's volume of
-- this product cost above what the same volume would have cost at the chain benchmark - so it
-- ranks by cash at stake rather than by percentage, and a 2% premium on a high-volume staple
-- outranks a 40% premium on something bought twice. This is the list to take into a
-- renegotiation. Only positive premiums are listed; a product with a single supplier is its own
-- benchmark and can never appear.

CLEAR COLUMNS
CLEAR BREAKS

SET LINESIZE 142
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 6 - TOP 15 SUPPLIER / PRODUCT LINES BY COST PREMIUM' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS &yr_from TO &yr_to)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN supplier_name HEADING 'Supplier' FORMAT A30
COLUMN product_id HEADING 'Product|Code' FORMAT A7
COLUMN product_name HEADING 'Product' FORMAT A24
COLUMN category_name HEADING 'Category' FORMAT A20
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN supplier_cost HEADING 'Supplier|(RM/unit)' FORMAT 990.0000
COLUMN bench_cost HEADING 'Benchmark|(RM/unit)' FORMAT 990.0000
COLUMN premium_pct HEADING 'Premium|%' FORMAT S990.00
COLUMN premium_rm HEADING 'Premium|(RM)' FORMAT 999,990.00

WITH YEAR_LINES AS
(
    SELECT supplierID, supplierName, productID, productName, categoryName,
           quantityOrdered AS qty, unitPurchaseCost AS cost
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus <> 'CANCELLED'
),
BENCHMARK AS
(
    SELECT productID,
           SUM(qty * cost) / NULLIF(SUM(qty), 0) AS bench_cost
    FROM YEAR_LINES
    GROUP BY productID
),
SUPP_PROD AS
(
    SELECT
        L.supplierID,
        MAX(L.supplierName)  AS supplierName,
        L.productID,
        MAX(L.productName)   AS productName,
        MAX(L.categoryName)  AS categoryName,
        SUM(L.qty)           AS qty_ordered,
        SUM(L.qty * L.cost) / NULLIF(SUM(L.qty), 0) AS supplier_cost,
        MAX(B.bench_cost)                           AS bench_cost,
        SUM(L.qty * L.cost) - SUM(L.qty * B.bench_cost) AS premium_rm
    FROM YEAR_LINES L
    JOIN BENCHMARK B ON B.productID = L.productID
    GROUP BY L.supplierID, L.productID
)
SELECT
    supplier_id, supplier_name, product_id, product_name, category_name,
    qty_ordered, supplier_cost, bench_cost, premium_pct, premium_rm
FROM
(
    SELECT
        supplier_id, supplier_name, product_id, product_name, category_name,
        qty_ordered, supplier_cost, bench_cost, premium_pct, premium_rm
    FROM
    (
        SELECT
            supplierID   AS supplier_id,
            supplierName AS supplier_name,
            productID    AS product_id,
            productName  AS product_name,
            categoryName AS category_name,
            qty_ordered,
            ROUND(supplier_cost, 4) AS supplier_cost,
            ROUND(bench_cost, 4)    AS bench_cost,
            ROUND((supplier_cost / NULLIF(bench_cost, 0) - 1) * 100, 2) AS premium_pct,
            ROUND(premium_rm, 2)    AS premium_rm
        FROM SUPP_PROD
        WHERE premium_rm > 0
    )
    ORDER BY premium_rm DESC
)
WHERE ROWNUM <= 15
ORDER BY premium_rm DESC;


-- SECTION 7: DUAL-SOURCED LINES AND THE REALLOCATION OPPORTUNITY
-- Section 6 asks whether a supplier is expensive. This asks the operational question that follows:
-- is there somewhere else to buy it? Only products carried by two or more suppliers in the year can
-- appear, because a single-sourced line has no alternative to move to. For each such line the
-- cheapest supplier of that product becomes the reference, and every dearer supplier of the same
-- product is listed with what its own volume would have cost at the reference price.
-- Saving (RM) is therefore an upper bound on a pure price reallocation - it assumes the cheaper
-- supplier could absorb the volume at the same unit cost, which is a commercial question the data
-- cannot answer. Read it as a ranked shortlist for negotiation, not as a forecast.
-- Fill rate and lead time for both sides are shown deliberately: a cheaper alternative that fills
-- worse is not an improvement, and the comparison is only actionable when cost and service agree.

CLEAR COLUMNS
CLEAR BREAKS

SET LINESIZE 134
TTITLE CENTER 'SUPPLIER PERFORMANCE AND PROCUREMENT COST' SKIP 1 -
       CENTER 'SECTION 7 - TOP 15 DUAL-SOURCED LINES BY REALLOCATION SAVING' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS &yr_from TO &yr_to)' SKIP 2

COLUMN supplier_id HEADING 'Supp|Code' FORMAT A6
COLUMN product_id HEADING 'Product|Code' FORMAT A7
COLUMN product_name HEADING 'Product' FORMAT A24
COLUMN qty_ordered HEADING 'Quantity|Ordered' FORMAT 9,999,990
COLUMN this_cost HEADING 'This Supp|(RM/unit)' FORMAT 990.0000
COLUMN this_fill HEADING 'This Supp|Fill %' FORMAT 990.00
COLUMN this_lead HEADING 'This Supp|Lead Days' FORMAT 990.00 NULL '-'
COLUMN best_supplier HEADING 'Cheapest|Alt' FORMAT A6
COLUMN best_cost HEADING 'Alt Cost|(RM/unit)' FORMAT 990.0000
COLUMN best_fill HEADING 'Alt|Fill %' FORMAT 990.00
COLUMN best_lead HEADING 'Alt Lead|Days' FORMAT 990.00 NULL '-'
COLUMN cost_gap_pct HEADING 'Cost|Gap %' FORMAT S990.00
COLUMN saving_rm HEADING 'Saving|(RM)' FORMAT 999,990.00

WITH YEAR_LINES AS
(
    SELECT supplierID, productID, productName,
           quantityOrdered AS qty, quantityReceived AS qty_rec,
           unitPurchaseCost AS cost, leadTimeDays AS lead_days
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus <> 'CANCELLED'
),
SUPP_PROD AS
(
    SELECT
        supplierID,
        productID,
        MAX(productName) AS productName,
        SUM(qty)         AS qty,
        SUM(qty * cost) / NULLIF(SUM(qty), 0)      AS wcost,
        SUM(qty_rec) / NULLIF(SUM(qty), 0) * 100   AS fill_rate_pct,
        AVG(lead_days)                             AS avg_lead
    FROM YEAR_LINES
    GROUP BY supplierID, productID
),
MULTI_SOURCED AS
(
    /* Two or more suppliers carried this product this year */
    SELECT productID
    FROM SUPP_PROD
    GROUP BY productID
    HAVING COUNT(*) > 1
),
RANKED AS
(
    SELECT SP.supplierID, SP.productID, SP.productName, SP.qty, SP.wcost,
           SP.fill_rate_pct, SP.avg_lead,
           ROW_NUMBER() OVER (PARTITION BY SP.productID ORDER BY SP.wcost) AS cost_rank
    FROM SUPP_PROD SP
    JOIN MULTI_SOURCED M ON M.productID = SP.productID
),
CHEAPEST AS
(
    SELECT productID,
           supplierID    AS best_supplier,
           wcost         AS best_cost,
           fill_rate_pct AS best_fill,
           avg_lead      AS best_lead
    FROM RANKED
    WHERE cost_rank = 1
)
SELECT
    supplier_id, product_id, product_name, qty_ordered,
    this_cost, this_fill, this_lead,
    best_supplier, best_cost, best_fill, best_lead,
    cost_gap_pct, saving_rm
FROM
(
    SELECT
        supplier_id, product_id, product_name, qty_ordered,
        this_cost, this_fill, this_lead,
        best_supplier, best_cost, best_fill, best_lead,
        cost_gap_pct, saving_rm
    FROM
    (
        SELECT
            R.supplierID   AS supplier_id,
            R.productID    AS product_id,
            R.productName  AS product_name,
            R.qty          AS qty_ordered,
            ROUND(R.wcost, 4)          AS this_cost,
            ROUND(R.fill_rate_pct, 2)  AS this_fill,
            ROUND(R.avg_lead, 2)       AS this_lead,
            C.best_supplier,
            ROUND(C.best_cost, 4)      AS best_cost,
            ROUND(C.best_fill, 2)      AS best_fill,
            ROUND(C.best_lead, 2)      AS best_lead,
            ROUND((R.wcost / NULLIF(C.best_cost, 0) - 1) * 100, 2)  AS cost_gap_pct,
            ROUND((R.wcost - C.best_cost) * R.qty, 2)               AS saving_rm
        FROM RANKED R
        JOIN CHEAPEST C ON C.productID = R.productID
        WHERE R.cost_rank > 1
    )
    ORDER BY saving_rm DESC
)
WHERE ROWNUM <= 15
ORDER BY saving_rm DESC;


TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_year
UNDEFINE yr_label
UNDEFINE yr_from
UNDEFINE yr_to
UNDEFINE two_from
UNDEFINE two_to
UNDEFINE all_from
UNDEFINE all_to
SET LINESIZE 190
SET VERIFY ON

PROMPT
PROMPT ============================================================
PROMPT END OF REPORT - SUPPLIER PERFORMANCE AND PROCUREMENT COST
PROMPT ============================================================
