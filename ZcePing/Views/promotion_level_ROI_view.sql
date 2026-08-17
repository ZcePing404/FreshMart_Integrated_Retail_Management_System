CREATE OR REPLACE VIEW VW_PROMOTION_ROI_SUMMARY AS

WITH PROMO_TOTAL AS
(
    SELECT
        promotion_key,
        promotion_name,
        start_date,
        end_date,
        campaign_days,

        MAX(budget_amount) AS budget_amount,

        SUM(pre_units) AS pre_units,
        SUM(during_units) AS during_units,
        SUM(post_units) AS post_units,

        SUM(pre_net_sales) AS pre_net_sales,
        SUM(during_net_sales) AS during_net_sales,
        SUM(post_net_sales) AS post_net_sales,

        SUM(pre_gross_profit) AS pre_gross_profit,
        SUM(during_gross_profit) AS during_gross_profit,
        SUM(post_gross_profit) AS post_gross_profit,

        SUM(during_discount) AS during_discount

    FROM VW_PROMOTION_RESPONSE_DETAIL

    GROUP BY
        promotion_key,
        promotion_name,
        start_date,
        end_date,
        campaign_days
)

SELECT
    promotion_key,
    promotion_name,
    start_date,
    end_date,
    campaign_days,

    budget_amount,

    pre_units,
    during_units,
    post_units,

    ROUND(pre_net_sales, 2)
        AS pre_net_sales,

    ROUND(during_net_sales, 2)
        AS during_net_sales,

    ROUND(post_net_sales, 2)
        AS post_net_sales,

    ROUND(pre_gross_profit, 2)
        AS pre_gross_profit,

    ROUND(during_gross_profit, 2)
        AS during_gross_profit,

    ROUND(post_gross_profit, 2)
        AS post_gross_profit,

    ROUND(during_discount, 2)
        AS during_discount,

    /* ---------------------------------------------
       PRE is normalized to 100
       --------------------------------------------- */
    CASE
        WHEN pre_units = 0 THEN NULL
        ELSE ROUND(
            during_units / pre_units * 100,
            2
        )
    END AS during_unit_index,

    CASE
        WHEN pre_units = 0 THEN NULL
        ELSE ROUND(
            post_units / pre_units * 100,
            2
        )
    END AS post_unit_index,

    /* ---------------------------------------------
       Unit Lift %
       --------------------------------------------- */
    CASE
        WHEN pre_units = 0 THEN NULL
        ELSE ROUND(
            (during_units - pre_units)
            / pre_units * 100,
            2
        )
    END AS unit_lift_pct,

    /* ---------------------------------------------
       PRE Margin %
       --------------------------------------------- */
    CASE
        WHEN pre_net_sales = 0 THEN NULL
        ELSE ROUND(
            pre_gross_profit
            / pre_net_sales
            * 100,
            2
        )
    END AS pre_margin_pct,

    /* ---------------------------------------------
       During Margin %
       --------------------------------------------- */
    CASE
        WHEN during_net_sales = 0 THEN NULL
        ELSE ROUND(
            during_gross_profit
            / during_net_sales
            * 100,
            2
        )
    END AS during_margin_pct,

    /* ---------------------------------------------
       Margin change in percentage points
       --------------------------------------------- */
    CASE
        WHEN pre_net_sales = 0
          OR during_net_sales = 0
        THEN NULL

        ELSE ROUND(
            (
                during_gross_profit
                / during_net_sales
                * 100
            )
            -
            (
                pre_gross_profit
                / pre_net_sales
                * 100
            ),
            2
        )
    END AS margin_change_pp,

    /* ---------------------------------------------
       Baseline GP

       PRE and POST windows are the same length
       as the campaign, therefore their average
       represents expected campaign-period GP.
       --------------------------------------------- */
    ROUND(
        (pre_gross_profit + post_gross_profit) / 2,
        2
    ) AS expected_baseline_gp,

    /* ---------------------------------------------
       Incremental GP
       --------------------------------------------- */
    ROUND(
        during_gross_profit
        -
        (
            (pre_gross_profit + post_gross_profit) / 2
        ),
        2
    ) AS incremental_gp,

    /* ---------------------------------------------
       ROI %
       --------------------------------------------- */
    CASE
        WHEN budget_amount IS NULL
          OR budget_amount = 0
        THEN NULL

        ELSE ROUND(
            (
                during_gross_profit
                -
                (
                    (pre_gross_profit
                     + post_gross_profit) / 2
                )
                -
                budget_amount
            )
            / budget_amount
            * 100,
            2
        )
    END AS roi_pct

FROM PROMO_TOTAL;