CREATE OR REPLACE VIEW VW_RPT_SUPPLIER_SUMMARY AS
SELECT
    supplierID,
    supplierName,

    COUNT(DISTINCT purchaseOrderID)
        AS purchase_orders,

    SUM(quantityOrdered)
        AS qty_ordered,

    SUM(quantityReceived)
        AS qty_received,

    ROUND(
        SUM(quantityReceived) /
        SUM(quantityOrdered) * 100,
        2
    ) AS fill_rate_pct,

    ROUND(
        AVG(leadTimeDays),
        2
    ) AS avg_lead_time_days,

    ROUND(
        SUM(received_purchase_value),
        2
    ) AS received_purchase_value

FROM VW_RPT_PROCUREMENT

WHERE purchaseStatus <> 'CANCELLED'

GROUP BY
    supplierID,
    supplierName;