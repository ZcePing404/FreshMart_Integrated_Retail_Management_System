SET SQLBLANKLINES ON;
CREATE OR REPLACE VIEW VW_PROMOTION_RESPONSE_DETAIL AS
WITH PROMO_WINDOWS AS (
    SELECT p.promotion_key,
           p.promotionName,
           p.campaignChannel,
           p.startDate,
           p.endDate,
           p.startDate - (p.endDate - p.startDate + 1) AS pre_start_date,
           p.startDate - 1 AS pre_end_date,
           p.endDate + 1 AS post_start_date,
           p.endDate + (p.endDate - p.startDate + 1) AS post_end_date
    FROM promotion_dim p
    WHERE p.promotion_key <> 0
      AND p.startDate IS NOT NULL
      AND p.endDate IS NOT NULL
      AND p.endDate >= p.startDate
),
PROMO_PRODUCTS AS (
    SELECT sf.promotion_key,
           pd.productID
    FROM sales_fact sf
    JOIN product_dim pd
      ON pd.product_key = sf.product_key
    WHERE sf.promotion_key <> 0
    GROUP BY sf.promotion_key, pd.productID
),
PROMO_PRODUCT_KEYS AS (
    SELECT pp.promotion_key,
           pd.product_key
    FROM PROMO_PRODUCTS pp
    JOIN product_dim pd
      ON pd.productID = pp.productID
    GROUP BY pp.promotion_key, pd.product_key
),
RELEVANT_SALES AS (
    SELECT pw.promotion_key,
           pw.promotionName,
           sf.branch_key,
           cd.membershipTier,
           sf.quantitySold,
           sf.netSalesAmount,
           sf.grossProfitAmount,
           sf.discountAmount,
           CASE
               WHEN dd.cal_date BETWEEN pw.pre_start_date AND pw.pre_end_date
                    AND sf.promotion_key = 0 THEN 'PRE'
               WHEN dd.cal_date BETWEEN pw.startDate AND pw.endDate
                    AND sf.promotion_key = pw.promotion_key THEN 'DURING'
               WHEN dd.cal_date BETWEEN pw.post_start_date AND pw.post_end_date
                    AND sf.promotion_key = 0 THEN 'POST'
           END AS phase
    FROM PROMO_WINDOWS pw
    JOIN PROMO_PRODUCT_KEYS ppk
      ON ppk.promotion_key = pw.promotion_key
    JOIN sales_fact sf
      ON sf.product_key = ppk.product_key
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    JOIN customer_dim cd
      ON cd.customer_key = sf.customer_key
    WHERE dd.cal_date BETWEEN pw.pre_start_date AND pw.post_end_date
      AND (pw.campaignChannel = 'ALL'
           OR (pw.campaignChannel = 'IN_STORE' AND sf.salesChannel = 'IN_STORE')
           OR (pw.campaignChannel = 'ONLINE' AND sf.salesChannel IN ('WEB','MOBILE_APP')))
      AND ((dd.cal_date BETWEEN pw.pre_start_date AND pw.pre_end_date AND sf.promotion_key = 0)
           OR (dd.cal_date BETWEEN pw.startDate AND pw.endDate AND sf.promotion_key = pw.promotion_key)
           OR (dd.cal_date BETWEEN pw.post_start_date AND pw.post_end_date AND sf.promotion_key = 0))
),
AGG AS (
    SELECT promotion_key,
           promotionName,
           branch_key,
           membershipTier,
           SUM(CASE WHEN phase = 'PRE' THEN quantitySold ELSE 0 END) AS pre_units,
           SUM(CASE WHEN phase = 'DURING' THEN quantitySold ELSE 0 END) AS during_units,
           SUM(CASE WHEN phase = 'POST' THEN quantitySold ELSE 0 END) AS post_units,
           SUM(CASE WHEN phase = 'PRE' THEN netSalesAmount ELSE 0 END) AS pre_net_sales,
           SUM(CASE WHEN phase = 'DURING' THEN netSalesAmount ELSE 0 END) AS during_net_sales,
           SUM(CASE WHEN phase = 'PRE' THEN grossProfitAmount ELSE 0 END) AS pre_gross_profit,
           SUM(CASE WHEN phase = 'DURING' THEN grossProfitAmount ELSE 0 END) AS during_gross_profit,
           SUM(CASE WHEN phase = 'POST' THEN grossProfitAmount ELSE 0 END) AS post_gross_profit,
           SUM(CASE WHEN phase = 'DURING' THEN discountAmount ELSE 0 END) AS during_discount
    FROM RELEVANT_SALES
    WHERE phase IS NOT NULL
    GROUP BY promotion_key,
             promotionName,
             branch_key,
             membershipTier
)
SELECT a.promotion_key,
       a.promotionName AS promotion_name,
       bd.branchName AS branch_name,
       a.membershipTier AS membership_tier,
       a.pre_units,
       a.during_units,
       a.post_units,
       ROUND(a.pre_net_sales, 2) AS pre_net_sales,
       ROUND(a.during_net_sales, 2) AS during_net_sales,
       ROUND(a.pre_gross_profit, 2) AS pre_gross_profit,
       ROUND(a.during_gross_profit, 2) AS during_gross_profit,
       ROUND(a.post_gross_profit, 2) AS post_gross_profit,
       ROUND(a.during_discount, 2) AS during_discount
FROM AGG a
JOIN branch_dim bd
  ON bd.branch_key = a.branch_key;
