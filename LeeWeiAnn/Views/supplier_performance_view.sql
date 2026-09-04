-- VIEWS FOR SECTION 3.1.2: SUPPLIER PERFORMANCE AND PROCUREMENT COST
--
-- Two views, both OLAP-only:
--   VW_SUPPLIER_PROCUREMENT_DETAIL   - one row per PURCHASE_ORDER_ITEM, the PURCHASE_FACT grain,
--                                      joined to all five dimensions with DATE_DIM role-played
--                                      twice (order date and received date).
--   VW_SUPPLIER_YEAR_PERFORMANCE     - one row per supplier per order year, cancelled lines
--                                      excluded, carrying the report's core outputs.
--
-- WHY THE COST INDEX IS NOT A COLUMN HERE. Suppliers specialise by category - SUP06 is 67%
-- Household, SUP08 65% Snacks - so AVG(unitPurchaseCost) compares different baskets and is not
-- a like-for-like measure. Every cross-supplier cost figure in the report is instead indexed
-- against a per-product chain benchmark, computed in each report section's own WITH clause at
-- the grain that section uses: (productID, order_year) for the annual sections and
-- (productID, order_year_quarter) for the quarterly one. Those two grains do NOT roll up into
-- one another, so a single benchmark column baked into this view would silently corrupt
-- whichever section did not match its grain. The benchmark stays in the report.
--
-- purchaseStatus is a HEADER status stamped onto every line of the order: 10,794 of 11,156 lines
-- read 'PARTIAL' and 3,560 of those were in fact received in full. Grouping on it says almost
-- nothing. fulfilment_class / full_flag / part_flag / nil_flag re-derive the state from the
-- quantities on each line, which is what the report actually groups by.
--
-- purchaseLineAmount is quantityOrdered * unitPurchaseCost - the ORDERED value, and a line
-- amount rather than an order header total, so summing it is allowed. There is no stored
-- received value; received_purchase_value derives it. The two are not interchangeable and the
-- report labels which is which.
--
-- leadTimeDays is ReceivedDate - OrderDate. ExpectedDeliveryDate is dropped at the OLAP
-- boundary, so no on-time-delivery percentage can be computed from the warehouse - do not add
-- one. leadTimeDays is NULL on all 181 cancelled lines and populated on all 10,975 others, so
-- AVG(leadTimeDays) is safe once cancelled lines are filtered out.
--
-- PURCHASE_FACT.product_key and .staff_key already carry the SCD2 version effective on the
-- order date (verified: 11,156 of 11,156 lines fall inside their product's effective band), so
-- these joins need no date band. SUPPLIER_DIM and BRANCH_DIM are Type 1 and have no
-- effective_* columns at all. Grouping is always on productID, never product_key, because one
-- product spans several SCD2 versions.
--
-- STAFF_DIM is joined because it belongs to this report's OLAP set and it supplies
-- the drill-down identity. No section aggregates by staff: none of the report's nine core
-- outputs is a staff measure.
--
-- Cancelled lines are KEPT in the detail view and flagged, so a report can count them as a
-- supplier reliability signal. The summary view and every performance measure exclude them.

SET SQLBLANKLINES ON

CREATE OR REPLACE VIEW VW_SUPPLIER_PROCUREMENT_DETAIL AS
SELECT
    /* Order-date context - the date the commitment was made */
    OD.cal_date             AS order_date,
    OD.cal_year             AS order_year,
    OD.cal_year_month       AS order_year_month,
    OD.cal_quarter          AS order_quarter,
    OD.cal_year_quarter     AS order_year_quarter,
    OD.month_name           AS order_month_name,

    /* Received-date context - NULL until the goods arrive */
    RD.cal_date             AS received_date,
    RD.cal_year             AS received_year,
    RD.cal_year_quarter     AS received_year_quarter,

    SP.supplierID,
    SP.supplierName,
    SP.city                 AS supplier_city,
    SP.state                AS supplier_state,

    PD.productID,
    PD.productName,
    PD.categoryID,
    PD.categoryName,
    PD.unitMeasure,

    BD.branchID,
    BD.branchName,
    BD.state                AS branch_state,

    ST.staffID,
    ST.staffName,

    PF.purchaseOrderID,
    PF.purchaseStatus,

    /* Measures as stored on the fact */
    PF.quantityOrdered,
    PF.quantityReceived,
    PF.unitPurchaseCost,
    PF.purchaseLineAmount,
    PF.leadTimeDays,

    /* Derived measures */
    ROUND(PF.quantityReceived * PF.unitPurchaseCost, 2)  AS received_purchase_value,
    PF.quantityOrdered - PF.quantityReceived             AS shortfall_quantity,
    ROUND(PF.quantityReceived
          / NULLIF(PF.quantityOrdered, 0) * 100, 2)      AS fill_rate_pct,

    /* Line-level fulfilment state, re-derived from the quantities rather than read from the
       header status. The four flags are mutually exclusive and always sum to 1 per line. */
    CASE
        WHEN PF.purchaseStatus = 'CANCELLED'                THEN 'CANCELLED'
        WHEN PF.quantityReceived = PF.quantityOrdered       THEN 'FULL'
        WHEN PF.quantityReceived = 0                        THEN 'NIL'
        ELSE 'PART'
    END AS fulfilment_class,

    CASE WHEN PF.purchaseStatus <> 'CANCELLED'
              AND PF.quantityReceived = PF.quantityOrdered THEN 1 ELSE 0 END AS full_flag,
    CASE WHEN PF.purchaseStatus <> 'CANCELLED'
              AND PF.quantityReceived > 0
              AND PF.quantityReceived < PF.quantityOrdered THEN 1 ELSE 0 END AS part_flag,
    CASE WHEN PF.purchaseStatus <> 'CANCELLED'
              AND PF.quantityReceived = 0                  THEN 1 ELSE 0 END AS nil_flag,
    CASE WHEN PF.purchaseStatus = 'CANCELLED'              THEN 1 ELSE 0 END AS cancelled_flag
FROM PURCHASE_FACT PF
JOIN      DATE_DIM     OD ON OD.date_key     = PF.order_date_key
LEFT JOIN DATE_DIM     RD ON RD.date_key     = PF.received_date_key
JOIN      SUPPLIER_DIM SP ON SP.supplier_key = PF.supplier_key
JOIN      PRODUCT_DIM  PD ON PD.product_key  = PF.product_key
JOIN      BRANCH_DIM   BD ON BD.branch_key   = PF.branch_key
JOIN      STAFF_DIM    ST ON ST.staff_key    = PF.staff_key;



-- Supplier x order year rollup. Cancelled lines are excluded here, so every measure below is a
-- performance measure on orders the supplier actually committed to fulfil.
--
-- Both an unweighted and a quantity-weighted unit cost are exposed. The report's core
-- output names "average unit purchase cost", which avg_unit_cost provides literally; but a
-- straight average over lines lets a handful of small lines outvote a bulk one, so
-- wavg_unit_cost is what the report's cost sections actually use.
--
-- The name is VW_SUPPLIER_YEAR_PERFORMANCE, not ..._PERFORMANCE_SUMMARY, because Oracle 11g caps
-- identifiers at 30 characters and that spelling is 31. 

CREATE OR REPLACE VIEW VW_SUPPLIER_YEAR_PERFORMANCE AS
SELECT
    order_year,
    supplierID,
    supplierName,
    supplier_state,

    COUNT(DISTINCT purchaseOrderID)     AS purchase_orders,
    COUNT(*)                            AS order_lines,
    COUNT(DISTINCT productID)           AS products_supplied,
    COUNT(DISTINCT branchID)            AS branches_served,

    SUM(quantityOrdered)                AS qty_ordered,
    SUM(quantityReceived)               AS qty_received,
    SUM(shortfall_quantity)             AS shortfall_quantity,
    ROUND(SUM(quantityReceived)
          / NULLIF(SUM(quantityOrdered), 0) * 100, 2)  AS fill_rate_pct,

    ROUND(AVG(unitPurchaseCost), 4)     AS avg_unit_cost,
    ROUND(SUM(purchaseLineAmount)
          / NULLIF(SUM(quantityOrdered), 0), 4)        AS wavg_unit_cost,
    ROUND(SUM(purchaseLineAmount), 2)          AS ordered_value,
    ROUND(SUM(received_purchase_value), 2)     AS received_value,

    ROUND(AVG(leadTimeDays), 2)         AS avg_lead_time_days,
    MAX(leadTimeDays)                   AS max_lead_time_days,

    SUM(full_flag)                      AS full_lines,
    SUM(part_flag)                      AS part_lines,
    SUM(nil_flag)                       AS nil_lines,
    ROUND(SUM(full_flag)
          / NULLIF(COUNT(*), 0) * 100, 2)              AS full_line_pct
FROM VW_SUPPLIER_PROCUREMENT_DETAIL
WHERE purchaseStatus <> 'CANCELLED'
GROUP BY order_year, supplierID, supplierName, supplier_state;
