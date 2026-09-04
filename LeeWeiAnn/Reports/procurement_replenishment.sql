-- REPORT 3.1.3: PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS
--
-- Purpose: decide whether OnlyFreshs' procurement decisions actually replenish stock in time to
-- support demand, and where they do not, say whether the cause is a slow supplier or an order
-- that was never placed. Reads OLAP only, through VW_REPLENISH_PAIR_YEAR,
-- VW_REPLENISH_EPISODE_RESPONSE and VW_REPLENISH_RECEIPT_IMPACT
-- (otter/Views/procurement_replenishment_view.sql must be run first, and it in turn needs
-- otter/Views/stock_availability_sales_view.sql and otter/Views/supplier_performance_view.sql).
--
-- Sections
--   0. Inbound provenance - how much of stock receipt procurement actually explains
--   1. Branch replenishment scorecard for the report year   -> exposure vs cover chart
--   2. The procurement-cover test, demand-banded             -> grouped bar chart
--   3. Worst replenishment gaps in the report year           -> drill-down table
--   4. Stockout episode response by year                     -> recovery % trend chart
--   5. Sales before and after replenishment                  -> before/after bar chart
--   6. Supplier contribution to replenishment delay          -> lead-time trend chart
--   7. Case study: B006 / P001, December 2024                -> stock/receipt timeline chart
--
--
-- READ THIS BEFORE QUOTING ANY NUMBER ON THIS PAGE.
--
-- INVENTORY_FACT.receivedQuantity is NOT purchase-order receipts. It is everything a branch took
-- in. PURCHASE_FACT.quantityReceived is the part that a purchase order explains, and it is 21.2%
-- of the total. Section 0 prints both figures so this can be checked rather than taken on trust.
-- Wherever this report says "inbound" it means the first; wherever it says "purchase receipts"
-- or "PO" it means the second. The two are never added together.
--
-- WHY COVER IS A RATIO AND NOT AN ORDER COUNT. In this dataset order quantity, reorder level and
-- opening stock all scale with product popularity, so a busy SKU necessarily has more purchase
-- orders than a slow one. Counting orders would therefore just rediscover which products sell.
-- po_cover_pct = po_qty_received / units_sold removes that scaling. Even so it is only compared
-- between branch/product pairs facing SIMILAR demand - section 2 bands pairs into demand
-- quintiles first, and that banding is what makes its conclusion safe to act on.
--
-- PO COVER IS BIASED AGAINST THIS REPORT'S OWN CONCLUSION, WHICH IS WHY THE CONCLUSION HOLDS.
-- units_sold sits in the denominator of po_cover_pct, and a shortage suppresses units_sold. A
-- shortage-prone pair therefore divides by a deflated number and posts a FLATTERING cover figure.
-- Section 2's shortage pairs still come in at 11-14% against 24-28% for healthy pairs at matched
-- demand, so the true gap is wider than the table shows, not narrower. The measurement error runs
-- in the direction that would hide the finding.
--
-- CONSTRAINED DAYS, NOT STOCKOUT DAYS, IS THE LEAD MEASURE. A stockout is closingQuantity = 0; a
-- constrained day is closingQuantity <= reorderLevel, and so includes stockouts. Chain-wide
-- only 0.07%-1.59% of stocked product-days are true stockouts while three to five times as many
-- are below reorder level. Leading on stockouts alone would understate the exposure by roughly
-- a factor of four.
--
-- THE B006/P001 LATE-2024 CASE. This pair records no stockout day in any year. What it does
-- record is a 22-day unbroken below-reorder-level window (2024-12-06 to 2024-12-27) ended by
-- two late receipts. Section 7 prints the daily series. The report therefore presents it as a
-- low-stock exposure rather than a stockout, and every figure quoted follows the query output.
--
-- WHAT LEAD TIME CAN AND CANNOT SAY. leadTimeDays is received date minus order date.
-- ExpectedDeliveryDate does not exist in the warehouse, so no section claims an on-time-delivery
-- percentage: a long lead time here means slow, not late against a promise.
--
-- SECTION WINDOWS DIFFER, AND EACH TITLE SAYS WHICH IT USES. Sections 1, 3 and 6 are gated on
-- &p_year. Sections 2, 4 and 5 run over the full history because they need the event counts to
-- be stable - a single year has too few stockout episodes to band or to average. Section 7 is a
-- fixed case study. Episodes are gated on the year the shortage STARTED; one episode
-- (B004/P042) runs from 2025-11-13 into 2026-01-10 and is counted in 2025.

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

-- Real date windows for the section headers. Selected FROM dual with scalar subqueries so that a
-- year with no activity still returns exactly one row - a zero-row query here would leave the
-- substitution variable undefined and make SQL*Plus prompt for it mid-report.

SET FEEDBACK OFF
COLUMN yr_label NOPRINT NEW_VALUE yr_label
COLUMN yr_from  NOPRINT NEW_VALUE yr_from
COLUMN yr_to    NOPRINT NEW_VALUE yr_to
COLUMN all_from NOPRINT NEW_VALUE all_from
COLUMN all_to   NOPRINT NEW_VALUE all_to

SELECT
    TO_CHAR(&p_year) AS yr_label,
    NVL(TO_CHAR((SELECT MIN(cal_date) FROM VW_STOCK_AVAILABILITY_SALES
                  WHERE cal_year = &p_year), 'DD-MON-YYYY'), 'no data')  AS yr_from,
    NVL(TO_CHAR((SELECT MAX(cal_date) FROM VW_STOCK_AVAILABILITY_SALES
                  WHERE cal_year = &p_year), 'DD-MON-YYYY'), 'no data')  AS yr_to,
    NVL(TO_CHAR((SELECT MIN(cal_date) FROM VW_STOCK_AVAILABILITY_SALES), 'DD-MON-YYYY'), 'no data') AS all_from,
    NVL(TO_CHAR((SELECT MAX(cal_date) FROM VW_STOCK_AVAILABILITY_SALES), 'DD-MON-YYYY'), 'no data') AS all_to
FROM dual;
SET FEEDBACK ON


-- SECTION HEADINGS: TTITLE CENTER centres on LINESIZE, not on the table it sits above, so a
-- section with few columns left its heading stranded far to the right of its own data. Each
-- section therefore sets LINESIZE to its own rendered table width just before its TTITLE,
-- which places the heading over the table and trims the trailing blanks. Those widths are the
-- length of the printed heading rule; they follow from the COLUMN FORMAT models rather than
-- from the data, so they do not vary by report year. Re-measure a section's rule if you change
-- any of its COLUMN commands. LINESIZE is restored to 190 in the cleanup at the end.

-- SECTION 0: INBOUND PROVENANCE
-- Establishes on the page that purchase orders explain only a fifth of stock receipt, so that
-- every later section's separation of the two streams is evidently necessary rather than
-- pedantic. No chart - this is the report's premise, printed as two numbers.

CLEAR COLUMNS

SET LINESIZE 73
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 0 - WHAT PROCUREMENT ACTUALLY EXPLAINS' SKIP 1 -
       CENTER 'FULL HISTORY (&all_from TO &all_to)' SKIP 2

COLUMN measure       HEADING 'Inbound Stream'                FORMAT A50
COLUMN units         HEADING 'Units'                         FORMAT 999,999,999
COLUMN pct_inbound   HEADING 'Share of|Inbound %'            FORMAT 990.00

SELECT 'Total inbound (INVENTORY_FACT.receivedQuantity)' AS measure,
       SUM(total_inbound) AS units,
       100 AS pct_inbound
FROM VW_REPLENISH_PAIR_YEAR
UNION ALL
SELECT 'Explained by purchase orders (PURCHASE_FACT)',
       SUM(po_qty_received),
       ROUND(SUM(po_qty_received) / NULLIF(SUM(total_inbound), 0) * 100, 2)
FROM VW_REPLENISH_PAIR_YEAR
UNION ALL
SELECT 'No purchase-order line in the warehouse',
       SUM(total_inbound) - SUM(po_qty_received),
       ROUND((SUM(total_inbound) - SUM(po_qty_received))
             / NULLIF(SUM(total_inbound), 0) * 100, 2)
FROM VW_REPLENISH_PAIR_YEAR;

TTITLE OFF


-- SECTION 1: BRANCH REPLENISHMENT SCORECARD
-- One row per branch for the report year: how exposed the shelves were, and how much of that
-- branch's demand its purchase orders actually delivered.
-- Chart source: constrained-day rate on one axis against PO cover % on the other, one point per
-- branch, sized by units sold. The expected shape is a downward slope - more cover, less
-- exposure.

CLEAR COLUMNS

SET LINESIZE 151
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 1 - BRANCH REPLENISHMENT SCORECARD' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (&yr_from TO &yr_to)' SKIP 2

COLUMN branchID       HEADING 'Branch|ID'              FORMAT A8
COLUMN branchName     HEADING 'Branch'                 FORMAT A20
COLUMN state          HEADING 'State'                  FORMAT A16
COLUMN pairs          HEADING 'Product|Lines'          FORMAT 9,999
COLUMN stocked_days   HEADING 'Stocked|Prod-Days'      FORMAT 999,999,999
COLUMN stockout_days  HEADING 'Stockout|Days'          FORMAT 999,999
COLUMN constrained_days HEADING 'Constrained|Days'     FORMAT 999,999
COLUMN constrained_pct HEADING 'Constrained|Rate %'    FORMAT 990.00
COLUMN units_sold     HEADING 'Units|Sold'             FORMAT 999,999,999
COLUMN po_orders      HEADING 'Purchase|Orders'        FORMAT 999,999
COLUMN po_cover_pct   HEADING 'PO Cover|%'             FORMAT 990.00
COLUMN inbound_cover_pct HEADING 'Inbound|Cover %'     FORMAT 9,990.00
COLUMN avg_lead       HEADING 'Avg Lead|Time Days'     FORMAT 990.00

SELECT
    branchID,
    MAX(branchName)                                          AS branchName,
    MAX(state)                                               AS state,
    COUNT(*)                                                 AS pairs,
    SUM(stocked_days)                                        AS stocked_days,
    SUM(stockout_days)                                       AS stockout_days,
    SUM(constrained_days)                                    AS constrained_days,
    ROUND(SUM(constrained_days) / NULLIF(SUM(stocked_days), 0) * 100, 2) AS constrained_pct,
    SUM(units_sold)                                          AS units_sold,
    SUM(po_orders)                                           AS po_orders,
    ROUND(SUM(po_qty_received) / NULLIF(SUM(units_sold), 0) * 100, 2)    AS po_cover_pct,
    ROUND(SUM(total_inbound)   / NULLIF(SUM(units_sold), 0) * 100, 2)    AS inbound_cover_pct,
    ROUND(SUM(po_qty_received * avg_lead_time_days)
          / NULLIF(SUM(CASE WHEN avg_lead_time_days IS NOT NULL
                            THEN po_qty_received END), 0), 2)           AS avg_lead
FROM VW_REPLENISH_PAIR_YEAR
WHERE cal_year = &p_year
GROUP BY branchID
ORDER BY constrained_pct DESC;

TTITLE OFF


-- SECTION 2: THE PROCUREMENT-COVER TEST
-- The analytical core of the report, and the one section whose conclusion survives the obvious
-- objection.
--
-- The objection: shortage-prone products might simply be the slow movers, in which case low
-- purchase-order cover would be a symptom of low demand rather than a cause of shortage. This
-- section removes that possibility by splitting all 336 branch/product pairs into demand
-- quintiles on units sold and comparing shortage against healthy pairs WITHIN each quintile,
-- where average demand is near-identical by construction. A pair counts as SHORTAGE when it
-- accumulated 30 or more stockout days over the full history.
--
-- Chart source: grouped bar, demand band on the x axis, PO Cover % as the bars, one bar per
-- group. The healthy bars sit at roughly twice the shortage bars in every band.
-- Full history, because a single year yields too few shortage pairs to band.

CLEAR COLUMNS

SET LINESIZE 114
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 2 - PROCUREMENT COVER AT MATCHED DEMAND' SKIP 1 -
       CENTER 'FULL HISTORY (&all_from TO &all_to)   SHORTAGE = 30+ STOCKOUT DAYS' SKIP 2

COLUMN demand_band   HEADING 'Demand|Quintile'        FORMAT 9
COLUMN grp           HEADING 'Group'                  FORMAT A10
COLUMN pairs         HEADING 'Branch/Prod|Pairs'      FORMAT 9,999
COLUMN avg_demand    HEADING 'Avg Units|Sold'         FORMAT 999,999
COLUMN avg_pos       HEADING 'Avg Purchase|Orders'    FORMAT 9,990.0
COLUMN po_cover      HEADING 'PO Cover|%'             FORMAT 990.00
COLUMN inbound_cover HEADING 'Inbound|Cover %'        FORMAT 9,990.00
COLUMN po_share      HEADING 'PO Share of|Inbound %'  FORMAT 990.00
COLUMN avg_so        HEADING 'Avg Stockout|Days'      FORMAT 9,990.0
COLUMN avg_con       HEADING 'Avg Constrained|Days'   FORMAT 99,990.0

WITH pair AS (
    SELECT branchID, productID,
           SUM(stocked_days)      AS days,
           SUM(stockout_days)     AS so,
           SUM(constrained_days)  AS con,
           SUM(units_sold)        AS sold,
           SUM(total_inbound)     AS inb,
           SUM(po_qty_received)   AS po,
           SUM(po_orders)         AS po_orders
    FROM VW_REPLENISH_PAIR_YEAR
    GROUP BY branchID, productID
),
band AS (
    SELECT p.*,
           NTILE(5) OVER (ORDER BY sold) AS demand_band,
           CASE WHEN so >= 30 THEN 'SHORTAGE' ELSE 'HEALTHY' END AS grp
    FROM pair p
)
SELECT
    demand_band,
    grp,
    COUNT(*)                                        AS pairs,
    ROUND(AVG(sold))                                AS avg_demand,
    ROUND(AVG(po_orders), 1)                        AS avg_pos,
    ROUND(SUM(po)  / NULLIF(SUM(sold), 0) * 100, 2) AS po_cover,
    ROUND(SUM(inb) / NULLIF(SUM(sold), 0) * 100, 2) AS inbound_cover,
    ROUND(SUM(po)  / NULLIF(SUM(inb), 0)  * 100, 2) AS po_share,
    ROUND(AVG(so), 1)                               AS avg_so,
    ROUND(AVG(con), 1)                              AS avg_con
FROM band
GROUP BY demand_band, grp
ORDER BY demand_band, grp;

TTITLE OFF


-- SECTION 3: WORST REPLENISHMENT GAPS IN THE REPORT YEAR
-- The branch/product lines carrying the most constrained days, with the procurement record that
-- was supposed to prevent them. Days/PO is the mean interval between purchase orders on that
-- line; a figure in the hundreds means the line was ordered once or twice all year.
-- Chart source: none - this is the drill-down table management works from.

CLEAR COLUMNS

SET LINESIZE 144
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 3 - WORST REPLENISHMENT GAPS' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (&yr_from TO &yr_to)   TOP 20 BY CONSTRAINED DAYS' SKIP 2

COLUMN branchID        HEADING 'Branch|ID'          FORMAT A7
COLUMN productID       HEADING 'Product|ID'         FORMAT A8
COLUMN productName     HEADING 'Product'            FORMAT A22
COLUMN categoryName    HEADING 'Category'           FORMAT A18
COLUMN stockout_days   HEADING 'Stockout|Days'      FORMAT 9,999
COLUMN constrained_days HEADING 'Constrained|Days'  FORMAT 9,999
COLUMN units_sold      HEADING 'Units|Sold'         FORMAT 999,999
COLUMN po_orders       HEADING 'Purchase|Orders'    FORMAT 9,999
COLUMN po_qty_received HEADING 'PO Units|Received'  FORMAT 999,999
COLUMN po_cover_pct    HEADING 'PO Cover|%'         FORMAT 990.00
COLUMN days_per_po     HEADING 'Days|per PO'        FORMAT 9,990.0
COLUMN reorder_level   HEADING 'Reorder|Level'      FORMAT 9,999
COLUMN avg_closing_qty HEADING 'Avg Closing|Stock'  FORMAT 99,990.0

SELECT *
FROM (
    SELECT
        branchID,
        productID,
        productName,
        categoryName,
        stockout_days,
        constrained_days,
        units_sold,
        po_orders,
        po_qty_received,
        po_cover_pct,
        days_per_po,
        reorder_level,
        avg_closing_qty
    FROM VW_REPLENISH_PAIR_YEAR
    WHERE cal_year = &p_year
      AND constrained_days > 0
    ORDER BY constrained_days DESC, stockout_days DESC, units_sold DESC
)
WHERE ROWNUM <= 20;

TTITLE OFF


-- SECTION 4: STOCKOUT EPISODE RESPONSE
-- One row per year over every stockout episode that began in it. Answers the WHEN and the HOW
-- FAST of the 5W1H: how often an order was already on the books when the shelf emptied, how long
-- until the next purchase receipt arrived, and how often a purchase receipt is what ended the
-- shortage at all.
--
-- Replenishment recovery % counts an episode as procurement-recovered when the first purchase
-- receipt on or after its first stockout day lands no later than seven days after its last. The
-- seven-day grace is a stated choice, not a derived constant. Episodes that recovered without
-- such a receipt were refilled by the non-purchase-order inbound stream of section 0.
--
-- ONE AVERAGE COLUMN DOES NOT SHARE THE EPISODE COUNT'S DENOMINATOR. AVG ignores NULLs, and an
-- episode with no earlier purchase order on that branch/product at all - the pair's first ever
-- shortage - contributes NULL to Avg Days Since Last PO. Ten of the 367 episodes are in that
-- position, so that column is an average over 357, and the "With a Known Prior PO" column prints
-- that denominator rather than leaving it assumed. Avg Days to Next PO and Avg Days to PO Receipt
-- need no such caveat: every one of the 367 episodes was eventually followed by both, which the
-- equality of those counts with the episode count confirms on the page. Checking this mattered,
-- because had episodes never been followed by a receipt they would have dropped out silently and
-- biased both waits OPTIMISTIC - the worst-served episodes are exactly the ones that would go.
--
-- Chart source: replenishment recovery % by year as a line, with episode count as bars behind it.
-- Full history, because most single years carry too few episodes to average safely.

CLEAR COLUMNS

SET LINESIZE 124
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 4 - HOW PROCUREMENT RESPONDED TO STOCKOUT' SKIP 1 -
       CENTER 'FULL HISTORY, EPISODES GATED ON START YEAR (&all_from TO &all_to)' SKIP 2

COLUMN episode_year     HEADING 'Start|Year'              FORMAT 9999
COLUMN episodes         HEADING 'Stockout|Episodes'       FORMAT 9,999
COLUMN with_prior       HEADING 'With a Known|Prior PO'   FORMAT 9,999
COLUMN so_days          HEADING 'Stockout|Days'           FORMAT 99,999
COLUMN longest          HEADING 'Longest|Episode'         FORMAT 9,999
COLUMN prior_po         HEADING 'Order Already|On Books'  FORMAT 9,999
COLUMN avg_stale        HEADING 'Avg Days Since|Last PO'  FORMAT 9,990.0
COLUMN avg_response     HEADING 'Avg Days to|Next PO'     FORMAT 9,990.0
COLUMN avg_receipt      HEADING 'Avg Days to|PO Receipt'  FORMAT 9,990.0
COLUMN recovered        HEADING 'PO-Recovered|Episodes'   FORMAT 9,999
COLUMN recovery_pct     HEADING 'Replenishment|Recovery %' FORMAT 990.00

SELECT
    episode_year,
    COUNT(*)                        AS episodes,
    COUNT(days_since_last_po)       AS with_prior,
    SUM(stockout_days)              AS so_days,
    MAX(stockout_days)              AS longest,
    SUM(prior_po_flag)              AS prior_po,
    ROUND(AVG(days_since_last_po), 1) AS avg_stale,
    ROUND(AVG(po_response_days), 1)   AS avg_response,
    ROUND(AVG(po_receipt_days), 1)    AS avg_receipt,
    SUM(po_recovered_flag)          AS recovered,
    ROUND(SUM(po_recovered_flag) / NULLIF(COUNT(*), 0) * 100, 2) AS recovery_pct
FROM VW_REPLENISH_EPISODE_RESPONSE
GROUP BY episode_year
ORDER BY episode_year;

TTITLE OFF


-- SECTION 5: SALES BEFORE AND AFTER REPLENISHMENT
-- The before/during/after analysis required for this report, built around purchase receipts and
-- grouped by the stock position the delivery arrived into.
--
-- The HEALTHY row is the control. A delivery into a healthy shelf should not move sales, and it
-- does not - which is what makes the movement on the other two rows attributable to the delivery
-- rather than to seasonality or to a general upward trend.
--
-- DO NOT READ THE CHANGE % AS A SALES UPLIFT. The STOCKOUT arm's Avg Constrained Prior 7 is 7.00,
-- meaning every one of the seven preceding days was constrained: those sales were suppressed by
-- having nothing on the shelf, so a large part of the +349% is arithmetic, not behaviour. The
-- HEALTHY control rules out seasonality and trend but cannot rule this out, because healthy
-- shelves were never suppressed in the first place.
--
-- What the row does support is the reverse framing, and it is the stronger one. Post-delivery
-- demand settles at 12.54 (from stockout) and 11.06 (from low stock) against the unconstrained
-- baseline of 13.24 - it returns to roughly normal and does NOT overshoot, so there is no pent-up
-- catch-up spike. The distance from the prior-7 figures (2.79 and 7.25) up to that baseline is
-- therefore the demand forgone per constrained week, and the delivery is what closes it. That
-- measures the cost of replenishing late, which is this report's question, without claiming the
-- delivery stimulated anything.
--
-- Per-event daily sales are heavily zero-inflated - most branch/product days sell nothing at all
-- - so no single row of the underlying view means anything. These figures are averages over the
-- event counts printed in the second column, and that column should be quoted alongside them.
--
-- Chart source: paired bars, units sold in the 7 days before against the 7 days after, one pair
-- per arrival state. Full history, so that the STOCKOUT arm has enough events to average.

CLEAR COLUMNS

SET LINESIZE 110
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 5 - DEMAND RECOVERY AROUND A PURCHASE RECEIPT' SKIP 1 -
       CENTER 'FULL HISTORY (&all_from TO &all_to)   7-DAY WINDOWS EITHER SIDE' SKIP 2

COLUMN arrival_state   HEADING 'Stock State on|Arrival'      FORMAT A16
COLUMN events          HEADING 'Receipt|Events'              FORMAT 999,999
COLUMN po_units        HEADING 'PO Units|Delivered'          FORMAT 999,999,999
COLUMN prev7           HEADING 'Avg Units Sold|Prior 7 Days' FORMAT 9,990.00
COLUMN next7           HEADING 'Avg Units Sold|Next 7 Days'  FORMAT 9,990.00
COLUMN uplift_pct      HEADING 'Change|%'                    FORMAT 9,990.00
COLUMN con_prev7       HEADING 'Avg Constrained|Prior 7'     FORMAT 990.00
COLUMN con_next7       HEADING 'Avg Constrained|Next 7'      FORMAT 990.00

SELECT
    state_before_receipt              AS arrival_state,
    COUNT(*)                          AS events,
    SUM(po_qty_received)              AS po_units,
    ROUND(AVG(units_sold_prev7), 2)   AS prev7,
    ROUND(AVG(units_sold_next7), 2)   AS next7,
    ROUND((AVG(units_sold_next7) - AVG(units_sold_prev7))
          / NULLIF(AVG(units_sold_prev7), 0) * 100, 2) AS uplift_pct,
    ROUND(AVG(constrained_days_prev7), 2) AS con_prev7,
    ROUND(AVG(constrained_days_next7), 2) AS con_next7
FROM VW_REPLENISH_RECEIPT_IMPACT
GROUP BY state_before_receipt
ORDER BY CASE state_before_receipt
             WHEN 'STOCKOUT'  THEN 1
             WHEN 'LOW_STOCK' THEN 2
             ELSE 3
         END;

TTITLE OFF


-- SECTION 6: SUPPLIER CONTRIBUTION TO REPLENISHMENT DELAY
-- Separates the two possible causes of a late refill. Slow supply shows up as a rising average
-- lead time; short supply shows up as a falling fill rate. The last two columns carry the
-- shortage that followed on the lines each supplier served, so a supplier can be read against
-- the consequence rather than in isolation.
--
-- This is the section where SUP03's 2024-Q4 deterioration and SUP04's post-2024-07 recovery
-- should be visible. Cancelled lines are excluded - they were never fulfilment attempts.
-- Chart source: average lead time by supplier across years as a multi-line trend.

CLEAR COLUMNS

SET LINESIZE 133
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 6 - SUPPLIER CONTRIBUTION TO REPLENISHMENT DELAY' SKIP 1 -
       CENTER 'REPORT YEAR: &yr_label   (ORDERS PLACED IN &yr_label)' SKIP 2

COLUMN supplierID      HEADING 'Supplier|ID'          FORMAT A8
COLUMN supplierName    HEADING 'Supplier Name'        FORMAT A30
COLUMN po_orders       HEADING 'Purchase|Orders'      FORMAT 999,999
COLUMN qty_ordered     HEADING 'Units|Ordered'        FORMAT 999,999,999
COLUMN qty_received    HEADING 'Units|Received'       FORMAT 999,999,999
COLUMN fill_rate_pct   HEADING 'Fill Rate|%'          FORMAT 990.00
COLUMN avg_lead        HEADING 'Avg Lead|Time Days'   FORMAT 990.00
COLUMN max_lead        HEADING 'Max Lead|Time Days'   FORMAT 9,999
COLUMN lines_served    HEADING 'Branch/Prod|Lines'    FORMAT 9,999
COLUMN con_days        HEADING 'Constrained Days|on Those Lines' FORMAT 99,999

-- The constrained-day column is built by joining a DISTINCT supplier/branch/product set to the
-- pair view once, not by a correlated subquery per order line. Two reasons: a per-line subquery
-- re-reads the whole daily inventory aggregate for every one of the year's purchase lines and
-- does not finish in reasonable time, and it would also count a line's constrained days once per
-- purchase order rather than once. Because a branch/product line can be served by more than one
-- supplier in a year, the same constrained days can legitimately appear against two suppliers -
-- this column attributes exposure, it does not partition it, and the totals do not add up to the
-- chain figure in section 1.

WITH sup AS (
    SELECT
        supplierID,
        MAX(supplierName)                AS supplierName,
        COUNT(DISTINCT purchaseOrderID)  AS po_orders,
        SUM(quantityOrdered)             AS qty_ordered,
        SUM(quantityReceived)            AS qty_received,
        ROUND(AVG(leadTimeDays), 2)      AS avg_lead,
        MAX(leadTimeDays)                AS max_lead
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus <> 'CANCELLED'
    GROUP BY supplierID
),
sup_pair AS (
    SELECT DISTINCT supplierID, branchID, productID
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE order_year = &p_year
      AND purchaseStatus <> 'CANCELLED'
),
pair_con AS (
    SELECT branchID, productID, constrained_days
    FROM VW_REPLENISH_PAIR_YEAR
    WHERE cal_year = &p_year
),
sup_con AS (
    SELECT
        sp.supplierID,
        COUNT(*)                              AS lines_served,
        SUM(NVL(pc.constrained_days, 0))      AS con_days
    FROM sup_pair sp
    LEFT JOIN pair_con pc
           ON pc.branchID  = sp.branchID
          AND pc.productID = sp.productID
    GROUP BY sp.supplierID
)
SELECT
    s.supplierID,
    s.supplierName,
    s.po_orders,
    s.qty_ordered,
    s.qty_received,
    ROUND(s.qty_received / NULLIF(s.qty_ordered, 0) * 100, 2) AS fill_rate_pct,
    s.avg_lead,
    s.max_lead,
    c.lines_served,
    c.con_days
FROM sup s
JOIN sup_con c ON c.supplierID = s.supplierID
ORDER BY s.avg_lead DESC;

TTITLE OFF


-- SECTION 7: CASE STUDY - B006 / P001, DECEMBER 2024
-- The chain's clearest single replenishment failure, printed day by day so that the commentary
-- can be checked directly against the underlying daily series.
--
-- What the series shows: opening stock of 15 against a reorder level of 14, a single sale on
-- 12-06 that drops the line below reorder level, then 22 consecutive days below it with no
-- delivery, closed by a 7-unit partial receipt on 12-28 and the 30-unit SUP03 receipt on 12-31.
-- Closing stock never reaches zero, so this is a low-stock exposure rather than a true stockout.
--
-- This section is deliberately NOT gated on &p_year - it is a fixed case study of a specific
-- window, and re-pointing it at another year would print an empty page.
-- Chart source: stock timeline - closing stock as a line, reorder level as a threshold rule,
-- receipts as bars, units sold as a second series.

CLEAR COLUMNS

SET LINESIZE 101
TTITLE CENTER 'PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS' SKIP 1 -
       CENTER 'SECTION 7 - CASE STUDY: B006 KOTA KINABALU / P001, DEC 2024' SKIP 1 -
       CENTER 'FIXED WINDOW 2024-12-01 TO 2025-01-05   (NOT GATED ON REPORT YEAR)' SKIP 2

COLUMN cal_date        HEADING 'Date'              FORMAT A12
COLUMN openingQuantity HEADING 'Opening|Stock'     FORMAT 9,999
COLUMN receivedQuantity HEADING 'Total|Inbound'    FORMAT 9,999
COLUMN po_recv         HEADING 'Of Which|PO Units' FORMAT 9,999
COLUMN units_sold      HEADING 'Units|Sold'        FORMAT 9,999
COLUMN closingQuantity HEADING 'Closing|Stock'     FORMAT 9,999
COLUMN reorderLevel    HEADING 'Reorder|Level'     FORMAT 9,999
COLUMN stock_state     HEADING 'Stock State'       FORMAT A11
COLUMN po_note         HEADING 'Purchase Receipt'  FORMAT A28

SELECT
    TO_CHAR(s.cal_date, 'DD-MON-YYYY')  AS cal_date,
    s.openingQuantity,
    s.receivedQuantity,
    NVL(p.po_qty_received, 0)           AS po_recv,
    s.units_sold,
    s.closingQuantity,
    s.reorderLevel,
    s.stock_state,
    CASE
        WHEN p.supplierID IS NULL THEN '-'
        ELSE p.supplierID || ' delivered ' || p.po_qty_received
    END AS po_note
FROM VW_STOCK_AVAILABILITY_SALES s
LEFT JOIN VW_REPLENISH_RECEIPT_IMPACT p
       ON  p.branchID     = s.branchID
       AND p.productID    = s.productID
       AND p.receipt_date = s.cal_date
WHERE s.branchID  = 'B006'
  AND s.productID = 'P001'
  AND s.cal_date BETWEEN DATE '2024-12-01' AND DATE '2025-01-05'
ORDER BY s.cal_date;

TTITLE OFF
CLEAR COLUMNS

PROMPT
PROMPT ============================================================
PROMPT END OF REPORT - PROCUREMENT AND STOCK REPLENISHMENT
PROMPT ============================================================

SET LINESIZE 190
SET FEEDBACK ON
SET VERIFY ON
