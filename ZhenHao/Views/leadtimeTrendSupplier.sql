CREATE OR REPLACE VIEW VW_RPT_SUPPLIER_YEARLY AS
SELECT
    order_year,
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

GROUP BY
    order_year,
    supplierID,
    supplierName;