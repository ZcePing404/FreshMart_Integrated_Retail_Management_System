SET SQLBLANKLINES ON

CREATE OR REPLACE VIEW VW_RPT_RETURN_REASON_SUMMARY AS
WITH REASON_TOTAL AS
(
    SELECT
        returnReason,
        COUNT(returnItemID) AS return_items,
        COUNT(DISTINCT returnID) AS return_requests,
        SUM(quantityReturned) AS quantity_returned,
        SUM(refundAmount) AS refund_amount
    FROM RETURN_FACT
    GROUP BY returnReason
),
REASON_CALC AS
(
    SELECT
        returnReason,
        return_items,
        return_requests,
        quantity_returned,
        refund_amount,

        SUM(return_items) OVER ()
            AS total_return_items,

        SUM(return_items) OVER
        (
            ORDER BY
                return_items DESC,
                returnReason
            ROWS UNBOUNDED PRECEDING
        ) AS cumulative_return_items

    FROM REASON_TOTAL
)
SELECT
    returnReason,
    return_items,
    return_requests,
    quantity_returned,

    ROUND(
        refund_amount,
        2
    ) AS refund_amount,

    ROUND(
        return_items /
        total_return_items * 100,
        2
    ) AS reason_share_pct,

    ROUND(
        cumulative_return_items /
        total_return_items * 100,
        2
    ) AS cumulative_share_pct

FROM REASON_CALC;