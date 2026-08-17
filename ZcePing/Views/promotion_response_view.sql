SET SQLBLANKLINES ON;

CREATE OR REPLACE VIEW VW_PROMOTION_RESPONSE_DETAIL AS

WITH
/* =========================================================
   1. REAL PROMOTIONS ONLY

   PROMOTION_KEY = 0 remains in PROMOTION_DIM,
   but it is NOT treated as a real campaign.

   CASE protects Oracle from doing date arithmetic
   on the dummy No Promotion row.
   ========================================================= */
PROMO_WINDOWS AS
(
    SELECT
        p.promotion_key,
        p.promotionName,
        p.startDate,
        p.endDate,
        p.budgetAmount,

        CASE
            WHEN p.promotion_key <> 0
                 AND p.startDate IS NOT NULL
                 AND p.endDate IS NOT NULL
                 AND p.endDate >= p.startDate
            THEN p.endDate - p.startDate + 1
            ELSE NULL
        END AS campaign_days,

        CASE
            WHEN p.promotion_key <> 0
                 AND p.startDate IS NOT NULL
                 AND p.endDate IS NOT NULL
                 AND p.endDate >= p.startDate
            THEN
                p.startDate
                - (p.endDate - p.startDate + 1)
            ELSE NULL
        END AS pre_start_date,

        CASE
            WHEN p.promotion_key <> 0
                 AND p.startDate IS NOT NULL
                 AND p.endDate IS NOT NULL
                 AND p.endDate >= p.startDate
            THEN p.startDate - 1
            ELSE NULL
        END AS pre_end_date,

        CASE
            WHEN p.promotion_key <> 0
                 AND p.startDate IS NOT NULL
                 AND p.endDate IS NOT NULL
                 AND p.endDate >= p.startDate
            THEN p.endDate + 1
            ELSE NULL
        END AS post_start_date,

        CASE
            WHEN p.promotion_key <> 0
                 AND p.startDate IS NOT NULL
                 AND p.endDate IS NOT NULL
                 AND p.endDate >= p.startDate
            THEN
                p.endDate
                + (p.endDate - p.startDate + 1)
            ELSE NULL
        END AS post_end_date

    FROM promotion_dim p

    WHERE p.promotion_key <> 0
      AND p.startDate IS NOT NULL
      AND p.endDate IS NOT NULL
      AND p.endDate >= p.startDate
),


/* =========================================================
   2. DETERMINE PRODUCTS ACTUALLY SOLD UNDER EACH PROMOTION
   ========================================================= */
PROMO_PRODUCTS AS
(
    SELECT DISTINCT
        sf.promotion_key,
        pd.productID
    FROM sales_fact sf

    JOIN product_dim pd
        ON pd.product_key = sf.product_key

    WHERE sf.promotion_key <> 0
),


/* =========================================================
   3. ONE PRODUCT LABEL PER PRODUCT ID
   ========================================================= */
PRODUCT_LABELS AS
(
    SELECT
        productID,
        MAX(productName) AS productName,
        MAX(categoryName) AS categoryName
    FROM product_dim
    GROUP BY productID
),


/* =========================================================
   4. PRE-PROMOTION SALES

   IMPORTANT:
   sf.promotion_key = 0 is intentional here.

   We want ordinary non-promotional sales for the same
   products before the campaign.
   ========================================================= */
PRE_DATA AS
(
    SELECT
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier,

        SUM(sf.quantitySold) AS units,
        SUM(sf.netSalesAmount) AS net_sales,
        SUM(sf.grossProfitAmount) AS gross_profit,
        SUM(sf.discountAmount) AS discount_amount

    FROM PROMO_WINDOWS pw

    JOIN PROMO_PRODUCTS pp
        ON pp.promotion_key = pw.promotion_key

    JOIN sales_fact sf
        ON sf.promotion_key = 0

    JOIN date_dim dd
        ON dd.date_key = sf.date_key

    JOIN product_dim pd
        ON pd.product_key = sf.product_key
       AND pd.productID = pp.productID

    JOIN customer_dim cd
        ON cd.customer_key = sf.customer_key

    WHERE dd.cal_date BETWEEN
          pw.pre_start_date
          AND pw.pre_end_date

    GROUP BY
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier
),


/* =========================================================
   5. DURING-PROMOTION SALES
   ========================================================= */
DURING_DATA AS
(
    SELECT
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier,

        SUM(sf.quantitySold) AS units,
        SUM(sf.netSalesAmount) AS net_sales,
        SUM(sf.grossProfitAmount) AS gross_profit,
        SUM(sf.discountAmount) AS discount_amount

    FROM PROMO_WINDOWS pw

    JOIN PROMO_PRODUCTS pp
        ON pp.promotion_key = pw.promotion_key

    JOIN sales_fact sf
        ON sf.promotion_key = pw.promotion_key

    JOIN date_dim dd
        ON dd.date_key = sf.date_key

    JOIN product_dim pd
        ON pd.product_key = sf.product_key
       AND pd.productID = pp.productID

    JOIN customer_dim cd
        ON cd.customer_key = sf.customer_key

    WHERE dd.cal_date BETWEEN
          pw.startDate
          AND pw.endDate

    GROUP BY
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier
),


/* =========================================================
   6. POST-PROMOTION SALES

   Again promotion_key = 0 is intentional because these
   are baseline/non-promotional transactions.
   ========================================================= */
POST_DATA AS
(
    SELECT
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier,

        SUM(sf.quantitySold) AS units,
        SUM(sf.netSalesAmount) AS net_sales,
        SUM(sf.grossProfitAmount) AS gross_profit,
        SUM(sf.discountAmount) AS discount_amount

    FROM PROMO_WINDOWS pw

    JOIN PROMO_PRODUCTS pp
        ON pp.promotion_key = pw.promotion_key

    JOIN sales_fact sf
        ON sf.promotion_key = 0

    JOIN date_dim dd
        ON dd.date_key = sf.date_key

    JOIN product_dim pd
        ON pd.product_key = sf.product_key
       AND pd.productID = pp.productID

    JOIN customer_dim cd
        ON cd.customer_key = sf.customer_key

    WHERE dd.cal_date BETWEEN
          pw.post_start_date
          AND pw.post_end_date

    GROUP BY
        pw.promotion_key,
        pp.productID,
        sf.branch_key,
        cd.membershipTier
),


/* =========================================================
   7. CREATE ALL COMBINATIONS THAT EXIST IN
      PRE, DURING OR POST

   This prevents losing a branch/tier that only appears
   in one of the three periods.
   ========================================================= */
ALL_SEGMENTS AS
(
    SELECT
        promotion_key,
        productID,
        branch_key,
        membershipTier
    FROM PRE_DATA

    UNION

    SELECT
        promotion_key,
        productID,
        branch_key,
        membershipTier
    FROM DURING_DATA

    UNION

    SELECT
        promotion_key,
        productID,
        branch_key,
        membershipTier
    FROM POST_DATA
)


/* =========================================================
   FINAL DETAIL VIEW
   Grain:
   Promotion x Product x Branch x Membership Tier
   ========================================================= */
SELECT
    pw.promotion_key,
    pw.promotionName AS promotion_name,

    pw.startDate AS start_date,
    pw.endDate AS end_date,
    pw.campaign_days,

    pw.pre_start_date,
    pw.pre_end_date,
    pw.post_start_date,
    pw.post_end_date,

    pw.budgetAmount AS budget_amount,

    s.productID AS product_id,
    pl.productName AS product_name,
    pl.categoryName AS category_name,

    bd.branchID AS branch_id,
    bd.branchName AS branch_name,

    s.membershipTier AS membership_tier,

    NVL(pre.units, 0) AS pre_units,
    NVL(dur.units, 0) AS during_units,
    NVL(post.units, 0) AS post_units,

    ROUND(NVL(pre.net_sales, 0), 2)
        AS pre_net_sales,

    ROUND(NVL(dur.net_sales, 0), 2)
        AS during_net_sales,

    ROUND(NVL(post.net_sales, 0), 2)
        AS post_net_sales,

    ROUND(NVL(pre.gross_profit, 0), 2)
        AS pre_gross_profit,

    ROUND(NVL(dur.gross_profit, 0), 2)
        AS during_gross_profit,

    ROUND(NVL(post.gross_profit, 0), 2)
        AS post_gross_profit,

    ROUND(NVL(dur.discount_amount, 0), 2)
        AS during_discount

FROM ALL_SEGMENTS s

JOIN PROMO_WINDOWS pw
    ON pw.promotion_key = s.promotion_key

JOIN PRODUCT_LABELS pl
    ON pl.productID = s.productID

JOIN branch_dim bd
    ON bd.branch_key = s.branch_key

LEFT JOIN PRE_DATA pre
    ON pre.promotion_key = s.promotion_key
   AND pre.productID = s.productID
   AND pre.branch_key = s.branch_key
   AND NVL(pre.membershipTier, 'N/A')
       = NVL(s.membershipTier, 'N/A')

LEFT JOIN DURING_DATA dur
    ON dur.promotion_key = s.promotion_key
   AND dur.productID = s.productID
   AND dur.branch_key = s.branch_key
   AND NVL(dur.membershipTier, 'N/A')
       = NVL(s.membershipTier, 'N/A')

LEFT JOIN POST_DATA post
    ON post.promotion_key = s.promotion_key
   AND post.productID = s.productID
   AND post.branch_key = s.branch_key
   AND NVL(post.membershipTier, 'N/A')
       = NVL(s.membershipTier, 'N/A');