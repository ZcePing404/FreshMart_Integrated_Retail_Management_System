SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK OFF
SET HEADING ON
SET LINESIZE 190
SET PAGESIZE 100
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 15

CREATE OR REPLACE VIEW VW_RPT_PRODUCT_QUALITY_MONTHLY AS

WITH SALES_M AS
(
    SELECT
        DD.cal_year_month,
        DD.cal_year,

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

    JOIN DATE_DIM DD
        ON SF.date_key = DD.date_key

    JOIN PRODUCT_DIM PD
        ON SF.product_key = PD.product_key

    GROUP BY
        DD.cal_year_month,
        DD.cal_year,
        PD.productID,
        PD.productName,
        PD.categoryName
),

RATING_M AS
(
    SELECT
        DD.cal_year_month,
        DD.cal_year,

        PD.productID,
        PD.productName,
        PD.categoryName,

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

    JOIN DATE_DIM DD
        ON PRF.rating_date_key = DD.date_key

    JOIN PRODUCT_DIM PD
        ON PRF.product_key = PD.product_key

    GROUP BY
        DD.cal_year_month,
        DD.cal_year,
        PD.productID,
        PD.productName,
        PD.categoryName
),

RETURN_M AS
(
    SELECT
        DD.cal_year_month,
        DD.cal_year,

        PD.productID,
        PD.productName,
        PD.categoryName,

        COUNT(RF.returnItemID)
            AS return_item_count,

        COUNT(DISTINCT RF.returnID)
            AS return_request_count,

        SUM(RF.quantityReturned)
            AS quantity_returned,

        SUM(RF.refundAmount)
            AS refund_amount

    FROM RETURN_FACT RF

    JOIN DATE_DIM DD
        ON RF.request_date_key = DD.date_key

    JOIN PRODUCT_DIM PD
        ON RF.product_key = PD.product_key

    GROUP BY
        DD.cal_year_month,
        DD.cal_year,
        PD.productID,
        PD.productName,
        PD.categoryName
),

ALL_KEYS AS
(
    SELECT
        cal_year_month,
        productID
    FROM SALES_M

    UNION

    SELECT
        cal_year_month,
        productID
    FROM RATING_M

    UNION

    SELECT
        cal_year_month,
        productID
    FROM RETURN_M
)

SELECT
    K.cal_year_month,

    COALESCE(
        S.cal_year,
        R.cal_year,
        T.cal_year
    ) AS cal_year,

    K.productID,

    COALESCE(
        S.productName,
        R.productName,
        T.productName
    ) AS productName,

    COALESCE(
        S.categoryName,
        R.categoryName,
        T.categoryName
    ) AS categoryName,

    NVL(S.sold_order_items, 0)
        AS sold_order_items,

    NVL(S.units_sold, 0)
        AS units_sold,

    ROUND(
        NVL(S.net_sales, 0),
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
        WHEN NVL(S.units_sold, 0) = 0
        THEN NULL

        ELSE ROUND(
            NVL(T.quantity_returned, 0) /
            S.units_sold * 100,
            2
        )
    END AS return_unit_rate_pct

FROM ALL_KEYS K

LEFT JOIN SALES_M S
    ON K.cal_year_month = S.cal_year_month
   AND K.productID = S.productID

LEFT JOIN RATING_M R
    ON K.cal_year_month = R.cal_year_month
   AND K.productID = R.productID

LEFT JOIN RETURN_M T
    ON K.cal_year_month = T.cal_year_month
   AND K.productID = T.productID;