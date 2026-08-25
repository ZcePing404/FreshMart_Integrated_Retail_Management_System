CREATE OR REPLACE VIEW VW_RPT_FESTIVE_SALES AS
SELECT
    NVL(festive_event, 'NO FESTIVE EVENT') AS festive_event,
    COUNT(DISTINCT cal_date) AS number_of_days,
    SUM(total_orders) AS total_orders,
    ROUND(
        SUM(total_orders) /
        COUNT(DISTINCT cal_date),
        2
    ) AS avg_orders_per_day,
    ROUND(
        SUM(net_sales_amount) /
        COUNT(DISTINCT cal_date),
        2
    ) AS avg_sales_per_day,
    ROUND(
        SUM(gross_profit_amount) /
        COUNT(DISTINCT cal_date),
        2
    ) AS avg_profit_per_day
FROM VW_RPT_SALES_GROWTH_SEASON
GROUP BY NVL(festive_event, 'NO FESTIVE EVENT');