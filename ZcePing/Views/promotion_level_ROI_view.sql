CREATE OR REPLACE VIEW VW_PROMOTION_ROI_SUMMARY AS
WITH DETAIL_DATA AS (
    SELECT /*+ MATERIALIZE */
           promotion_key,
           promotion_name,
           branch_name,
           membership_tier,
           pre_units,
           during_units,
           pre_net_sales,
           during_net_sales,
           pre_gross_profit,
           during_gross_profit,
           post_gross_profit,
           during_discount
    FROM VW_PROMOTION_RESPONSE_DETAIL
),
PROMO_TOTAL AS (
    SELECT promotion_key,
           MAX(promotion_name) AS promotion_name,
           SUM(pre_units) AS pre_units,
           SUM(during_units) AS during_units,
           SUM(pre_net_sales) AS pre_net_sales,
           SUM(during_net_sales) AS during_net_sales,
           SUM(pre_gross_profit) AS pre_gross_profit,
           SUM(during_gross_profit) AS during_gross_profit,
           SUM(post_gross_profit) AS post_gross_profit,
           SUM(during_discount) AS during_discount
    FROM DETAIL_DATA
    GROUP BY promotion_key
),
TIER_SALES AS (
    SELECT promotion_key,
           membership_tier,
           SUM(during_net_sales) AS during_sales
    FROM DETAIL_DATA
    GROUP BY promotion_key, membership_tier
),
TIER_RANKED AS (
    SELECT promotion_key,
           membership_tier,
           ROW_NUMBER() OVER (
               PARTITION BY promotion_key
               ORDER BY during_sales DESC, membership_tier
           ) AS rn
    FROM TIER_SALES
),
BRANCH_SALES AS (
    SELECT promotion_key,
           branch_name,
           SUM(during_net_sales) AS during_sales
    FROM DETAIL_DATA
    GROUP BY promotion_key, branch_name
),
BRANCH_RANKED AS (
    SELECT promotion_key,
           branch_name,
           ROW_NUMBER() OVER (
               PARTITION BY promotion_key
               ORDER BY during_sales DESC, branch_name
           ) AS rn
    FROM BRANCH_SALES
),
CALC AS (
    SELECT pt.promotion_key,
           pt.promotion_name,
           pm.promotionType AS promotion_type,
           pm.startDate AS start_date,
           pm.endDate AS end_date,
           pm.budgetAmount AS budget_amount,
           pt.during_gross_profit,
           pt.during_discount,
           CASE
               WHEN pt.pre_units = 0 THEN NULL
               ELSE ROUND((pt.during_units - pt.pre_units) / pt.pre_units * 100, 2)
           END AS unit_lift_pct,
           CASE
               WHEN pt.pre_net_sales = 0 OR pt.during_net_sales = 0 THEN NULL
               ELSE ROUND(
                   (pt.during_gross_profit / pt.during_net_sales * 100)
                   - (pt.pre_gross_profit / pt.pre_net_sales * 100),
                   2
               )
           END AS margin_change_pp,
           ROUND(
               pt.during_gross_profit
               - ((pt.pre_gross_profit + pt.post_gross_profit) / 2),
               2
           ) AS incremental_gp
    FROM PROMO_TOTAL pt
    JOIN promotion_dim pm
      ON pm.promotion_key = pt.promotion_key
)
SELECT c.promotion_name,
       c.promotion_type,
       c.start_date,
       c.end_date,
       c.budget_amount,
       ROUND(c.during_gross_profit, 2) AS during_gross_profit,
       ROUND(c.during_discount, 2) AS during_discount,
       c.unit_lift_pct,
       c.margin_change_pp,
       c.incremental_gp,
       CASE
           WHEN c.budget_amount IS NULL OR c.budget_amount = 0 THEN NULL
           ELSE ROUND((c.incremental_gp - c.budget_amount) / c.budget_amount * 100, 2)
       END AS roi_pct,
       tr.membership_tier AS top_tier,
       br.branch_name AS top_branch
FROM CALC c
LEFT JOIN TIER_RANKED tr
  ON tr.promotion_key = c.promotion_key
 AND tr.rn = 1
LEFT JOIN BRANCH_RANKED br
  ON br.promotion_key = c.promotion_key
 AND br.rn = 1;
