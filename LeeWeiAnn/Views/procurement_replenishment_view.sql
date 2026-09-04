-- VIEWS FOR REPORT 3.1.3: PROCUREMENT AND STOCK REPLENISHMENT EFFECTIVENESS
--
-- Three views, all OLAP-only:
--   VW_REPLENISH_PAIR_YEAR        - one row per branch x product x year. Puts the procurement
--                                   side (PURCHASE_FACT, via the Section 3.1.2 detail view) and the
--                                   stock side (INVENTORY_FACT, via the Section 3.1.1 daily view) on
--                                   one row so procurement effort can be measured against the
--                                   shortage it was supposed to prevent.
--   VW_REPLENISH_EPISODE_RESPONSE - one row per stockout episode, carrying the procurement
--                                   response to it: was an order already placed, how fast did
--                                   one follow, and did a purchase receipt end the shortage.
--   VW_REPLENISH_RECEIPT_IMPACT   - one row per branch x product x purchase-receipt day, with
--                                   the stock state going in and the 7 days of demand either
--                                   side, for the before/during/after replenishment analysis.
--
-- These build on the two Section 3.1.1 views (VW_STOCK_AVAILABILITY_SALES, VW_STOCK_SHORTAGE_EPISODE)
-- and the Section 3.1.2 detail view (VW_SUPPLIER_PROCUREMENT_DETAIL). Run
-- otter/Views/stock_availability_sales_view.sql and otter/Views/supplier_performance_view.sql
-- before this file.
--
--
-- THE ONE FACT THAT GOVERNS THIS WHOLE REPORT: receivedQuantity IS NOT PURCHASE RECEIPTS.
--
-- INVENTORY_FACT.receivedQuantity totals 1,208,191 units across the warehouse.
-- PURCHASE_FACT.quantityReceived totals 256,527. Purchase orders therefore account for 21.2%
-- of everything the branches took in; the other 78.8% arrives with no purchase-order line
-- behind it anywhere in the warehouse. Both figures are OLAP-computable and the report prints
-- them, so the claim can be checked on the page.
--
-- The consequence is that receivedQuantity and quantityReceived must never be added, compared
-- as if they were the same measure, or used interchangeably to describe "replenishment". These
-- views keep them as two separate columns - total_inbound and po_qty_received - and every
-- ratio built on them says which one it used. po_share_inbound_pct is the share of a pair's
-- inbound that procurement actually explains, and it is a headline measure, not a footnote.
--
--
-- PO_COVER_PCT - the report's central measure, and why it is normalised.
--
--     po_cover_pct = po_qty_received / units_sold * 100
--
-- the share of a branch/product's actual demand that purchase orders delivered over the same
-- period. Raw purchase-order counts cannot be compared across products: order quantity, reorder
-- level and opening stock all scale with product popularity in this dataset, so a slow-moving
-- SKU has fewer orders AND less demand, and a raw count would simply credit the busy products
-- for being busy. Dividing received quantity by units sold removes that scaling and makes a
-- fast-moving and a slow-moving SKU directly comparable. inbound_cover_pct is the same ratio
-- computed on total inbound, and the gap between the two is the non-purchase-order stream.
--
-- The report never quotes po_cover_pct across pairs of different demand without banding on
-- demand first (section 2 does this with NTILE on units_sold), because the measure is only
-- meaningful between pairs facing comparable demand.
--
--
-- REPLENISHMENT RECOVERY % - definition, stated here because the measure needs an explicit rule.
--
-- Per stockout episode, next_po_receipt_date is the first purchase receipt for the same
-- branch/product on or after the episode's first stockout day. The episode counts as
-- procurement-recovered (po_recovered_flag = 1) when that receipt lands on or before
-- episode_end_date + 7 - close enough in time that the purchase order plausibly ended the
-- shortage. Replenishment recovery % is then SUM(po_recovered_flag) / COUNT(*) * 100 over the
-- episodes in scope. Episodes that recovered without a purchase receipt in that window
-- recovered on the non-purchase-order inbound stream, which is the point the measure exposes.
-- The 7-day grace is a choice, not a derived constant; it is stated on the report page.
--
-- prior_po_flag is deliberately a separate question - was an order ALREADY on the books in the
-- 30 days before the shortage began. It is computed with EXISTS, not a join, so an episode with
-- two qualifying orders still counts once.
--
--
-- TWO CANDIDATE CASE STUDIES, AND WHY ONLY ONE IS USED.
--
--   B006/P001 late 2024 is the usable one. It produced NO stockout day at all: closing stock
--   ran from 15 down to 9 against a reorder level of 14, giving a 22-day unbroken
--   below-reorder-level window from 2024-12-06 to 2024-12-27, closed by a 7-unit partial
--   receipt on 12-28 and the 30-unit SUP03 receipt on 12-31. The episode is a genuine
--   replenishment failure; it is a low-stock exposure, not a stockout.
--
--   B003/P014 mid 2025 is not usable. Average closing stock over Mar-Aug 2025 is roughly
--   870-960 units against a reorder level of 11, with zero stockout and zero low-stock days.
--   The report does not cite it.
--
-- Chain-wide, stockout days are scarce (0.07%-1.59% of stocked product-days by year) while
-- below-reorder-level days are three to five times as common. Every section therefore leads on
-- constrained days - the union of stockout and low stock, defined as
-- closingQuantity <= reorderLevel - and treats stockout as the severe subset.
--
--
-- GRAIN AND JOIN NOTES.
-- Grouping is always on branchID and productID, never on the surrogate keys, because one
-- product spans several SCD2 versions. INVENTORY_FACT.product_key and PURCHASE_FACT.product_key
-- already carry the version effective on their own date, so no join here needs a date band.
-- The procurement and stock sides are aggregated to a common grain in separate inline views and
-- then joined, so neither can fan the other out. The join is LEFT from the stock side: a
-- branch/product/year with stock but no purchase order is exactly the case the report is
-- looking for and must not be dropped.

SET SQLBLANKLINES ON

CREATE OR REPLACE VIEW VW_REPLENISH_PAIR_YEAR AS
SELECT
    inv.cal_year,
    inv.branchID,
    inv.branchName,
    inv.state,
    inv.productID,
    inv.productName,
    inv.categoryID,
    inv.categoryName,

    /* Stock-side exposure, from INVENTORY_FACT */
    inv.stocked_days,
    inv.stockout_days,
    inv.low_stock_days,
    inv.constrained_days,
    ROUND(inv.stockout_days    / NULLIF(inv.stocked_days, 0) * 100, 2) AS stockout_rate_pct,
    ROUND(inv.constrained_days / NULLIF(inv.stocked_days, 0) * 100, 2) AS constrained_rate_pct,
    inv.avg_closing_qty,
    inv.reorder_level,
    inv.reorder_quantity,

    /* Demand actually served, from SALES_FACT */
    inv.units_sold,
    inv.net_sales,

    /* Everything the branch took in, purchase-order and non-purchase-order alike */
    inv.total_inbound,

    /* Procurement side, from PURCHASE_FACT. Cancelled lines were never fulfilment attempts. */
    NVL(po.po_orders, 0)      AS po_orders,
    NVL(po.qty_ordered, 0)    AS po_qty_ordered,
    NVL(po.qty_received, 0)   AS po_qty_received,
    NVL(po.suppliers, 0)      AS suppliers_used,
    po.avg_lead_time_days,
    po.max_lead_time_days,
    po.first_order_date,
    po.last_order_date,

    /* Normalised cover measures - see the header before comparing these across products */
    ROUND(NVL(po.qty_received, 0) / NULLIF(inv.units_sold, 0)    * 100, 2) AS po_cover_pct,
    ROUND(inv.total_inbound       / NULLIF(inv.units_sold, 0)    * 100, 2) AS inbound_cover_pct,
    ROUND(NVL(po.qty_received, 0) / NULLIF(inv.total_inbound, 0) * 100, 2) AS po_share_inbound_pct,

    /* Replenishment cadence: mean days of shelf life per purchase order placed */
    ROUND(inv.stocked_days / NULLIF(po.po_orders, 0), 1) AS days_per_po
FROM
(
    SELECT
        cal_year,
        branchID,
        MAX(branchName)   AS branchName,
        MAX(state)        AS state,
        productID,
        MAX(productName)  AS productName,
        MAX(categoryID)   AS categoryID,
        MAX(categoryName) AS categoryName,
        COUNT(*)                       AS stocked_days,
        SUM(stockout_flag)             AS stockout_days,
        SUM(low_stock_flag)            AS low_stock_days,
        SUM(constrained_flag)          AS constrained_days,
        SUM(receivedQuantity)          AS total_inbound,
        SUM(units_sold)                AS units_sold,
        ROUND(SUM(net_sales), 2)       AS net_sales,
        ROUND(AVG(closingQuantity), 1) AS avg_closing_qty,
        MAX(reorderLevel)              AS reorder_level,
        MAX(reorderQuantity)           AS reorder_quantity
    FROM VW_STOCK_AVAILABILITY_SALES
    GROUP BY cal_year, branchID, productID
) inv
LEFT JOIN
(
    SELECT
        order_year,
        branchID,
        productID,
        COUNT(DISTINCT purchaseOrderID) AS po_orders,
        COUNT(DISTINCT supplierID)      AS suppliers,
        SUM(quantityOrdered)            AS qty_ordered,
        SUM(quantityReceived)           AS qty_received,
        ROUND(AVG(leadTimeDays), 2)     AS avg_lead_time_days,
        MAX(leadTimeDays)               AS max_lead_time_days,
        MIN(order_date)                 AS first_order_date,
        MAX(order_date)                 AS last_order_date
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE purchaseStatus <> 'CANCELLED'
    GROUP BY order_year, branchID, productID
) po
    ON  po.order_year = inv.cal_year
    AND po.branchID   = inv.branchID
    AND po.productID  = inv.productID;



-- One row per stockout episode, with the procurement response wrapped around it.
--
-- The four date probes are correlated scalar subqueries rather than joins, so an episode with
-- several qualifying purchase orders still produces exactly one row - the fan-out that a plain
-- LEFT JOIN to the purchase detail would cause is the whole reason for this shape.
--
-- episode_year is the year the shortage STARTED. An episode can straddle a year boundary
-- (B004/P042 runs 2025-11-13 to 2026-01-10), so the report gates on episode_year and says so on
-- the page; episode_end_year is carried for anyone who needs the other convention.

CREATE OR REPLACE VIEW VW_REPLENISH_EPISODE_RESPONSE AS
SELECT
    b.branchID,
    b.branchName,
    b.state,
    b.productID,
    b.productName,
    b.categoryName,
    b.episode_start_date,
    b.episode_end_date,
    b.stockout_days,
    b.episode_year,
    b.episode_end_year,
    b.episode_start_month,

    b.last_po_order_before,
    b.next_po_order_date,
    b.next_po_receipt_date,
    b.next_po_receipt_qty,
    b.next_po_supplier,

    /* How stale the last order was when the shelf emptied */
    b.episode_start_date - b.last_po_order_before AS days_since_last_po,

    /* How quickly procurement reacted once the shelf was empty */
    b.next_po_order_date   - b.episode_start_date AS po_response_days,
    b.next_po_receipt_date - b.episode_start_date AS po_receipt_days,

    /* Did a purchase receipt plausibly end this shortage - see the header for the 7-day grace */
    CASE
        WHEN b.next_po_receipt_date IS NOT NULL
         AND b.next_po_receipt_date <= b.episode_end_date + 7 THEN 1
        ELSE 0
    END AS po_recovered_flag,

    /* Was an order already on the books in the 30 days before the shortage began */
    CASE
        WHEN b.last_po_order_before IS NOT NULL
         AND b.last_po_order_before >= b.episode_start_date - 30 THEN 1
        ELSE 0
    END AS prior_po_flag
FROM
(
    SELECT
        e.branchID,
        e.branchName,
        e.state,
        e.productID,
        e.productName,
        e.categoryName,
        e.episode_start_date,
        e.episode_end_date,
        e.stockout_days,
        e.episode_year,
        e.episode_end_year,
        e.episode_start_month,

        (SELECT MAX(d.order_date)
           FROM VW_SUPPLIER_PROCUREMENT_DETAIL d
          WHERE d.branchID  = e.branchID
            AND d.productID = e.productID
            AND d.purchaseStatus <> 'CANCELLED'
            AND d.order_date < e.episode_start_date)          AS last_po_order_before,

        (SELECT MIN(d.order_date)
           FROM VW_SUPPLIER_PROCUREMENT_DETAIL d
          WHERE d.branchID  = e.branchID
            AND d.productID = e.productID
            AND d.purchaseStatus <> 'CANCELLED'
            AND d.order_date >= e.episode_start_date)         AS next_po_order_date,

        (SELECT MIN(d.received_date)
           FROM VW_SUPPLIER_PROCUREMENT_DETAIL d
          WHERE d.branchID  = e.branchID
            AND d.productID = e.productID
            AND d.quantityReceived > 0
            AND d.received_date >= e.episode_start_date)      AS next_po_receipt_date,

        (SELECT SUM(d.quantityReceived)
           FROM VW_SUPPLIER_PROCUREMENT_DETAIL d
          WHERE d.branchID  = e.branchID
            AND d.productID = e.productID
            AND d.quantityReceived > 0
            AND d.received_date =
                (SELECT MIN(d2.received_date)
                   FROM VW_SUPPLIER_PROCUREMENT_DETAIL d2
                  WHERE d2.branchID  = e.branchID
                    AND d2.productID = e.productID
                    AND d2.quantityReceived > 0
                    AND d2.received_date >= e.episode_start_date)) AS next_po_receipt_qty,

        (SELECT MAX(d.supplierID)
           FROM VW_SUPPLIER_PROCUREMENT_DETAIL d
          WHERE d.branchID  = e.branchID
            AND d.productID = e.productID
            AND d.quantityReceived > 0
            AND d.received_date =
                (SELECT MIN(d2.received_date)
                   FROM VW_SUPPLIER_PROCUREMENT_DETAIL d2
                  WHERE d2.branchID  = e.branchID
                    AND d2.productID = e.productID
                    AND d2.quantityReceived > 0
                    AND d2.received_date >= e.episode_start_date)) AS next_po_supplier
    FROM VW_STOCK_SHORTAGE_EPISODE e
) b;



-- One row per branch x product x purchase-receipt day, with 7 days of demand either side.
--
-- The analytic windows are computed over the FULL daily series in the inner query and only then
-- restricted to receipt days by the join. Computing them after the join would measure the gap
-- between consecutive receipts instead of the gap in calendar days, which is a different and
-- wrong number.
--
-- RANGE - not ROWS - is what makes the window mean "7 calendar days". A branch/product series
-- has one row per stocked day, so the two coincide in the middle of a series but diverge at the
-- edges, where ROWS would silently reach further back in time than seven days.
--
-- state_before_receipt reads openingQuantity, the position at the START of the receipt day,
-- because closingQuantity already contains the delivery. Judging the shortage from the closing
-- figure would score every successful replenishment as healthy.
--
-- units_sold_prev7 and units_sold_next7 are zero-inflated: most branch/product days sell
-- nothing, and a constrained pair sells nothing more often still. Individual rows are therefore
-- noise. The report only ever aggregates them over hundreds of receipt events at a time and
-- prints the event count next to the result.

CREATE OR REPLACE VIEW VW_REPLENISH_RECEIPT_IMPACT AS
SELECT
    d.branchID,
    d.branchName,
    d.productID,
    d.productName,
    d.categoryName,
    d.cal_date        AS receipt_date,
    d.cal_year,
    d.cal_year_quarter,

    po.po_lines,
    po.po_qty_received,
    po.avg_lead_time_days,
    po.supplierID,

    d.openingQuantity AS opening_before_receipt,
    d.closingQuantity AS closing_after_receipt,
    d.receivedQuantity AS total_inbound_that_day,
    d.reorderLevel,

    CASE
        WHEN d.openingQuantity = 0                  THEN 'STOCKOUT'
        WHEN d.openingQuantity <= d.reorderLevel    THEN 'LOW_STOCK'
        ELSE 'HEALTHY'
    END AS state_before_receipt,

    CASE WHEN d.openingQuantity <= d.reorderLevel THEN 1 ELSE 0 END AS constrained_before_flag,

    d.units_sold_prev7,
    d.units_sold_next7,
    d.units_sold_next7 - d.units_sold_prev7 AS units_sold_change,
    d.constrained_days_prev7,
    d.constrained_days_next7
FROM
(
    SELECT
        s.branchID,
        s.branchName,
        s.productID,
        s.productName,
        s.categoryName,
        s.cal_date,
        s.cal_year,
        s.cal_year_quarter,
        s.openingQuantity,
        s.closingQuantity,
        s.receivedQuantity,
        s.reorderLevel,
        SUM(s.units_sold) OVER (
            PARTITION BY s.branchID, s.productID ORDER BY s.cal_date
            RANGE BETWEEN 7 PRECEDING AND 1 PRECEDING)        AS units_sold_prev7,
        SUM(s.units_sold) OVER (
            PARTITION BY s.branchID, s.productID ORDER BY s.cal_date
            RANGE BETWEEN 1 FOLLOWING AND 7 FOLLOWING)        AS units_sold_next7,
        SUM(s.constrained_flag) OVER (
            PARTITION BY s.branchID, s.productID ORDER BY s.cal_date
            RANGE BETWEEN 7 PRECEDING AND 1 PRECEDING)        AS constrained_days_prev7,
        SUM(s.constrained_flag) OVER (
            PARTITION BY s.branchID, s.productID ORDER BY s.cal_date
            RANGE BETWEEN 1 FOLLOWING AND 7 FOLLOWING)        AS constrained_days_next7
    FROM VW_STOCK_AVAILABILITY_SALES s
) d
JOIN
(
    SELECT
        branchID,
        productID,
        received_date,
        COUNT(*)                        AS po_lines,
        SUM(quantityReceived)           AS po_qty_received,
        ROUND(AVG(leadTimeDays), 2)     AS avg_lead_time_days,
        MAX(supplierID) KEEP (DENSE_RANK FIRST ORDER BY quantityReceived DESC) AS supplierID
    FROM VW_SUPPLIER_PROCUREMENT_DETAIL
    WHERE quantityReceived > 0
      AND received_date IS NOT NULL
    GROUP BY branchID, productID, received_date
) po
    ON  po.branchID      = d.branchID
    AND po.productID     = d.productID
    AND po.received_date = d.cal_date;
