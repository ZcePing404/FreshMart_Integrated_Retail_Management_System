CREATE OR REPLACE VIEW VW_BRANCH_REGIONAL_PERFORMANCE AS
WITH DATA_RANGE AS
(
    SELECT
        DD.cal_year AS report_year,
        MIN(DD.cal_date) AS period_start,
        MAX(DD.cal_date) AS period_end
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    GROUP BY DD.cal_year
),

CURRENT_BRANCH AS
(
    SELECT
        DD.cal_year AS report_year,
        BD.branchID AS branch_id,
        BD.branchName AS branch_name,
        BD.city,
        BD.state,
        CASE
            WHEN UPPER(BD.state) IN
                 ('KUALA LUMPUR', 'SELANGOR')
                THEN 'CENTRAL'
            WHEN UPPER(BD.state) = 'PENANG'
                THEN 'NORTHERN'
            WHEN UPPER(BD.state) IN
                 ('JOHOR', 'MELAKA')
                THEN 'SOUTHERN'
            WHEN UPPER(BD.state) = 'SABAH'
                THEN 'EAST MALAYSIA'
            ELSE 'OTHER'
        END AS region,
        BD.OpeningDate AS opening_date,
        COUNT(DISTINCT SF.orderID) AS completed_orders,
        SUM(SF.netSalesAmount) AS net_sales,
        SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    GROUP BY
        DD.cal_year,
        BD.branchID,
        BD.branchName,
        BD.city,
        BD.state,
        BD.OpeningDate,
        CASE
            WHEN UPPER(BD.state) IN
                 ('KUALA LUMPUR', 'SELANGOR')
                THEN 'CENTRAL'
            WHEN UPPER(BD.state) = 'PENANG'
                THEN 'NORTHERN'
            WHEN UPPER(BD.state) IN
                 ('JOHOR', 'MELAKA')
                THEN 'SOUTHERN'
            WHEN UPPER(BD.state) = 'SABAH'
                THEN 'EAST MALAYSIA'
            ELSE 'OTHER'
        END
),

PREVIOUS_BRANCH AS
(
    SELECT
        CB.report_year,
        CB.branch_id,
        SUM(SF.netSalesAmount) AS previous_sales
    FROM CURRENT_BRANCH CB
    JOIN DATA_RANGE DR ON DR.report_year = CB.report_year
    JOIN BRANCH_DIM BD ON BD.branchID = CB.branch_id
    JOIN SALES_FACT SF ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_date >= ADD_MONTHS(DR.period_start, -12)
      AND DD.cal_date <= ADD_MONTHS(DR.period_end, -12)
    GROUP BY
        CB.report_year,
        CB.branch_id
)

SELECT
    CB.report_year,
    CB.region,
    CB.state,
    CB.city,
    CB.branch_id,
    CB.branch_name,
    CB.completed_orders,
    ROUND(CB.net_sales, 2) AS net_sales,
    ROUND(CB.gross_profit, 2) AS gross_profit,
    ROUND(CB.gross_profit / NULLIF(CB.net_sales, 0) * 100, 2) AS gp_margin_pct,
    ROUND(CB.net_sales / NULLIF(CB.completed_orders, 0), 2) AS avg_order_value,
    ROUND(CB.net_sales / NULLIF(SUM(CB.net_sales) OVER (PARTITION BY CB.report_year), 0) * 100, 2) AS sales_contribution_pct,
    CASE
        WHEN PB.previous_sales IS NULL
        THEN NULL
        WHEN CB.opening_date > ADD_MONTHS(DR.period_start, -12)
        THEN NULL
        ELSE ROUND((CB.net_sales - PB.previous_sales) / NULLIF(PB.previous_sales, 0) * 100, 2)
    END AS yoy_sales_growth_pct
FROM CURRENT_BRANCH CB
JOIN DATA_RANGE DR ON DR.report_year = CB.report_year
LEFT JOIN PREVIOUS_BRANCH PB ON PB.report_year = CB.report_year
   AND PB.branch_id = CB.branch_id;