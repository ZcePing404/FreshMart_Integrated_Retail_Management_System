CREATE OR REPLACE VIEW VW_PRICE_CHANGE_DEMAND_PROFIT AS
WITH DATA_RANGE AS
(
    SELECT
        MIN(DD.cal_date) AS data_start,
        MAX(DD.cal_date) AS data_end
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
),

PRODUCT_VERSIONS AS
(
    SELECT
        PD.product_key,
        PD.productID AS product_id,
        PD.productName AS product_name,
        PD.categoryName,
        PD.standardSellingPrice AS standard_price,
        PD.standardUnitCost AS standard_cost,
        PD.effective_start_date,
        PD.effective_end_date,
        PD.is_current_flag,
        GREATEST(PD.effective_start_date, DR.data_start) AS analysis_start_date,
        LEAST(PD.effective_end_date, DR.data_end) AS analysis_end_date
    FROM PRODUCT_DIM PD
    CROSS JOIN DATA_RANGE DR
    WHERE PD.effective_start_date <= DR.data_end
      AND PD.effective_end_date >= DR.data_start
),

VERSION_METRICS AS
(
    SELECT
        PV.product_id,
        PV.product_name,
        PV.categoryName,
        PV.standard_price,
        PV.standard_cost,
        PV.effective_start_date,
        PV.effective_end_date,
        PV.is_current_flag,
        PV.analysis_start_date,
        PV.analysis_end_date,
        ROUND(NVL(SUM(SF.netSalesAmount), 0) / NULLIF(NVL(SUM(SF.quantitySold), 0), 0), 2) AS actual_avg_net_price,
        ROUND(NVL(SUM(SF.quantitySold), 0) / NULLIF((PV.analysis_end_date - PV.analysis_start_date + 1) / 30.4375, 0), 2) AS avg_monthly_units,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0), 2) AS gross_profit,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0) / NULLIF((PV.analysis_end_date - PV.analysis_start_date + 1) / 30.4375, 0), 2) AS avg_monthly_gp,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0) / NULLIF(NVL(SUM(SF.netSalesAmount), 0), 0) * 100, 2) AS gp_margin_pct
    FROM PRODUCT_VERSIONS PV
    LEFT JOIN SALES_FACT SF ON SF.product_key = PV.product_key
    GROUP BY
        PV.product_id,
        PV.product_name,
        PV.categoryName,
        PV.standard_price,
        PV.standard_cost,
        PV.effective_start_date,
        PV.effective_end_date,
        PV.is_current_flag,
        PV.analysis_start_date,
        PV.analysis_end_date
),

VERSION_COMPARISON AS
(
    SELECT
        VM.*,
        LAG(VM.standard_price)
        OVER
        (
            PARTITION BY VM.product_id
            ORDER BY VM.effective_start_date
        ) AS previous_price,
        LAG(VM.avg_monthly_units)
        OVER
        (
            PARTITION BY VM.product_id
            ORDER BY VM.effective_start_date
        ) AS previous_monthly_units
    FROM VERSION_METRICS VM
)

SELECT
    product_id,
    product_name,
    categoryName,
    effective_start_date,
    effective_end_date,
    is_current_flag,
    ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY effective_start_date) AS price_period_no,
    CASE
        WHEN is_current_flag = 'Y'
        THEN
            TO_CHAR(effective_start_date, 'DD-MON-YY') || ' - CURRENT'
        ELSE
            TO_CHAR(effective_start_date, 'DD-MON-YY') || ' - ' || TO_CHAR(effective_end_date,'DD-MON-YY')
    END AS price_period,
    standard_price,
    standard_cost,
    actual_avg_net_price,
    avg_monthly_units,
    gross_profit,
    avg_monthly_gp,
    gp_margin_pct,
    CASE
        WHEN previous_price IS NULL
          OR previous_price = 0
        THEN NULL
        ELSE
            ROUND((standard_price - previous_price) / previous_price * 100, 2)
    END AS price_change_pct,
    CASE
        WHEN previous_monthly_units IS NULL
          OR previous_monthly_units = 0
        THEN NULL
        ELSE
            ROUND((avg_monthly_units - previous_monthly_units) / previous_monthly_units * 100, 2)
    END AS demand_change_pct
FROM VERSION_COMPARISON;