CREATE OR REPLACE VIEW VW_RPT_PRODUCT_QUALITY_SUMMARY AS

WITH SALES_P AS
(
    SELECT
        PD.productID,
        PD.productName,
        PD.categoryName,

        COUNT(SF.orderItemID)
            AS sold_order_items,

        SUM(SF.quantitySold)
            AS units_sold,

        SUM(SF.netSalesAmount)
            AS net_sales

    FROM SALES_FACT SF

    JOIN PRODUCT_DIM PD
        ON SF.product_key = PD.product_key

    GROUP BY
        PD.productID,
        PD.productName,
        PD.categoryName
),

RATING_P AS
(
    SELECT
        PD.productID,

        COUNT(PRF.ratingID)
            AS rating_count,

        SUM(PRF.ratingScore)
            AS rating_score_sum,

        SUM(
            CASE
                WHEN PRF.ratingScore <= 3 THEN 1
                ELSE 0
            END
        ) AS low_rating_count

    FROM PRODUCT_RATING_FACT PRF

    JOIN PRODUCT_DIM PD
        ON PRF.product_key = PD.product_key

    GROUP BY PD.productID
),

RETURN_P AS
(
    SELECT
        PD.productID,

        COUNT(RF.returnItemID)
            AS return_item_count,

        COUNT(DISTINCT RF.returnID)
            AS return_request_count,

        SUM(RF.quantityReturned)
            AS quantity_returned,

        SUM(RF.refundAmount)
            AS refund_amount,

        AVG(RF.daysFromSaleToReturn)
            AS avg_days_to_return

    FROM RETURN_FACT RF

    JOIN PRODUCT_DIM PD
        ON RF.product_key = PD.product_key

    GROUP BY PD.productID
)

SELECT
    S.productID,
    S.productName,
    S.categoryName,

    S.sold_order_items,
    S.units_sold,

    ROUND(
        S.net_sales,
        2
    ) AS net_sales,

    NVL(R.rating_count, 0)
        AS rating_count,

    CASE
        WHEN NVL(R.rating_count, 0) = 0
        THEN NULL

        ELSE ROUND(
            R.rating_score_sum /
            R.rating_count,
            2
        )
    END AS avg_rating,

    NVL(R.low_rating_count, 0)
        AS low_rating_count,

    CASE
        WHEN NVL(R.rating_count, 0) = 0
        THEN NULL

        ELSE ROUND(
            R.low_rating_count /
            R.rating_count * 100,
            2
        )
    END AS low_rating_pct,

    NVL(T.return_item_count, 0)
        AS return_item_count,

    NVL(T.return_request_count, 0)
        AS return_request_count,

    NVL(T.quantity_returned, 0)
        AS quantity_returned,

    ROUND(
        NVL(T.refund_amount, 0),
        2
    ) AS refund_amount,

    CASE
        WHEN S.sold_order_items = 0
        THEN NULL

        ELSE ROUND(
            NVL(T.return_item_count, 0) /
            S.sold_order_items * 100,
            2
        )
    END AS return_item_rate_pct,

    CASE
        WHEN S.units_sold = 0
        THEN NULL

        ELSE ROUND(
            NVL(T.quantity_returned, 0) /
            S.units_sold * 100,
            2
        )
    END AS return_unit_rate_pct,

    ROUND(
        NVL(T.avg_days_to_return, 0),
        2
    ) AS avg_days_to_return

FROM SALES_P S

LEFT JOIN RATING_P R
    ON S.productID = R.productID

LEFT JOIN RETURN_P T
    ON S.productID = T.productID;

SELECT count(*)
FROM VW_RPT_PRODUCT_QUALITY_SUMMARY;