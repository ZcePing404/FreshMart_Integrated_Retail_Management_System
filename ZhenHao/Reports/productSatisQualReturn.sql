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

PROMPT
PROMPT ============================================================
PROMPT PRODUCT SATISFACTION, RETURN AND QUALITY REPORT
PROMPT ============================================================


-- ================================================================
-- SECTION 1: PRODUCT SATISFACTION AND RETURN RISK
-- Corresponds to:
-- Chart 2 - Products with Highest Return Rate
-- ================================================================

TTITLE CENTER 'PRODUCT SATISFACTION, RETURN AND QUALITY REPORT' SKIP 1 -
       CENTER 'PRODUCT SATISFACTION AND RETURN RISK' SKIP 2

COLUMN productID HEADING 'Product|ID' FORMAT A8
COLUMN productName HEADING 'Product' FORMAT A24
COLUMN categoryName HEADING 'Category' FORMAT A20
COLUMN units_sold HEADING 'Units|Sold' FORMAT 999,999,999
COLUMN rating_count HEADING 'Rating|Count' FORMAT 999,999
COLUMN avg_rating HEADING 'Average|Rating' FORMAT 990.00
COLUMN low_rating_pct HEADING 'Low Rating|%' FORMAT 990.00
COLUMN quantity_returned HEADING 'Units|Returned' FORMAT 999,999
COLUMN return_unit_rate_pct HEADING 'Return Unit|Rate %' FORMAT 990.00
COLUMN refund_amount HEADING 'Refund|(RM)' FORMAT 999,999,990.00

SELECT *
FROM
(
    SELECT
        productID,
        productName,
        categoryName,
        units_sold,
        rating_count,
        avg_rating,
        low_rating_pct,
        quantity_returned,
        return_unit_rate_pct,
        refund_amount

    FROM VW_RPT_PRODUCT_QUALITY_SUMMARY

    WHERE rating_count > 0

    ORDER BY
        return_unit_rate_pct DESC,
        avg_rating ASC
)
WHERE ROWNUM <= 15;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 2: QUALITY INCIDENT RATING TREND
-- Corresponds to:
-- Chart 1 - Average Rating Trend of Key Products
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'QUALITY INCIDENT RATING TREND' SKIP 2

COLUMN cal_year_month HEADING 'Month' FORMAT A10
COLUMN productID HEADING 'Product|ID' FORMAT A8
COLUMN productName HEADING 'Product' FORMAT A24
COLUMN rating_count HEADING 'Ratings' FORMAT 999,999
COLUMN avg_rating HEADING 'Average|Rating' FORMAT 990.00
COLUMN low_rating_pct HEADING 'Low Rating|%' FORMAT 990.00
COLUMN quantity_returned HEADING 'Units|Returned' FORMAT 999,999
COLUMN return_unit_rate_pct HEADING 'Return Unit|Rate %' FORMAT 990.00
COLUMN refund_amount HEADING 'Refund|(RM)' FORMAT 999,999,990.00

SELECT
    cal_year_month,
    productID,
    productName,
    rating_count,
    avg_rating,
    low_rating_pct,
    quantity_returned,
    return_unit_rate_pct,
    refund_amount

FROM VW_RPT_PRODUCT_QUALITY_MONTHLY

WHERE productID IN ('P019', 'P040')

ORDER BY
    cal_year_month,
    productID;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 3: RETURN REASON PARETO SUMMARY
-- Corresponds to:
-- Chart 3 - Pareto Analysis of Product Return Reasons
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'RETURN REASON PARETO SUMMARY' SKIP 2

COLUMN returnReason HEADING 'Return Reason' FORMAT A18
COLUMN return_items HEADING 'Return|Items' FORMAT 999,999
COLUMN return_requests HEADING 'Return|Requests' FORMAT 999,999
COLUMN quantity_returned HEADING 'Quantity|Returned' FORMAT 999,999
COLUMN refund_amount HEADING 'Refund|(RM)' FORMAT 999,999,990.00
COLUMN reason_share_pct HEADING 'Reason|Share %' FORMAT 990.00
COLUMN cumulative_share_pct HEADING 'Cumulative|Share %' FORMAT 990.00

SELECT
    returnReason,
    return_items,
    return_requests,
    quantity_returned,
    refund_amount,
    reason_share_pct,
    cumulative_share_pct

FROM VW_RPT_RETURN_REASON_SUMMARY

ORDER BY
    return_items DESC,
    returnReason;

TTITLE OFF
CLEAR COLUMNS


-- ================================================================
-- SECTION 4: BRANCH QUALITY AND RETURN EXPOSURE
-- Supporting management drill-down
-- ================================================================

PROMPT
PROMPT

TTITLE CENTER 'BRANCH QUALITY AND RETURN EXPOSURE' SKIP 2

COLUMN branchID HEADING 'Branch|ID' FORMAT A8
COLUMN branchName HEADING 'Branch' FORMAT A18
COLUMN units_sold HEADING 'Units|Sold' FORMAT 999,999,999
COLUMN quantity_returned HEADING 'Units|Returned' FORMAT 999,999
COLUMN return_rate_pct HEADING 'Return|Rate %' FORMAT 990.00
COLUMN avg_rating HEADING 'Average|Rating' FORMAT 990.00
COLUMN refund_amount HEADING 'Refund|(RM)' FORMAT 999,999,990.00

WITH SALES_B AS
(
    SELECT
        BD.branchID,
        BD.branchName,
        SUM(SF.quantitySold) AS units_sold

    FROM SALES_FACT SF

    JOIN BRANCH_DIM BD
        ON SF.branch_key = BD.branch_key

    GROUP BY
        BD.branchID,
        BD.branchName
),

RATING_B AS
(
    SELECT
        BD.branchID,
        COUNT(PRF.ratingID) AS rating_count,
        SUM(PRF.ratingScore) AS rating_score_sum

    FROM PRODUCT_RATING_FACT PRF

    JOIN BRANCH_DIM BD
        ON PRF.branch_key = BD.branch_key

    GROUP BY BD.branchID
),

RETURN_B AS
(
    SELECT
        BD.branchID,

        SUM(RF.quantityReturned)
            AS quantity_returned,

        SUM(RF.refundAmount)
            AS refund_amount

    FROM RETURN_FACT RF

    JOIN BRANCH_DIM BD
        ON RF.branch_key = BD.branch_key

    GROUP BY BD.branchID
)

SELECT
    S.branchID,
    S.branchName,
    S.units_sold,

    NVL(T.quantity_returned, 0)
        AS quantity_returned,

    ROUND(
        NVL(T.quantity_returned, 0) /
        S.units_sold * 100,
        2
    ) AS return_rate_pct,

    CASE
        WHEN NVL(R.rating_count, 0) = 0
        THEN NULL

        ELSE ROUND(
            R.rating_score_sum /
            R.rating_count,
            2
        )
    END AS avg_rating,

    ROUND(
        NVL(T.refund_amount, 0),
        2
    ) AS refund_amount

FROM SALES_B S

LEFT JOIN RATING_B R
    ON S.branchID = R.branchID

LEFT JOIN RETURN_B T
    ON S.branchID = T.branchID

ORDER BY
    return_rate_pct DESC;

TTITLE OFF
CLEAR COLUMNS


PROMPT
PROMPT ============================================================
PROMPT END OF PRODUCT SATISFACTION, RETURN AND QUALITY REPORT
PROMPT ============================================================

SET FEEDBACK ON
SET VERIFY ON