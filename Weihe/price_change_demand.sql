-- REPORT: PRICE CHANGE VS DEMAND AND PROFIT

SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET LINESIZE 150
SET PAGESIZE 60
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12

COLUMN available_product_id HEADING 'Product|ID' FORMAT A8
COLUMN available_product_name HEADING 'Product Name' FORMAT A30
COLUMN price_versions HEADING 'SCD2|Versions' FORMAT 999

SELECT
    productID AS available_product_id,
    MAX(productName) AS available_product_name,
    COUNT(*) AS price_versions
FROM PRODUCT_DIM
GROUP BY productID
HAVING COUNT(*) > 1
ORDER BY productID;

ACCEPT p_product_id CHAR PROMPT 'Enter Product ID: '

TTITLE CENTER 'PRICE CHANGE VS DEMAND AND PROFIT REPORT' SKIP 1 -
       CENTER 'PRODUCT ID: &p_product_id' SKIP 2

COLUMN price_period HEADING 'Price Period' FORMAT A24
COLUMN standard_price HEADING 'Standard|Price (RM)' FORMAT 999,990.00
COLUMN standard_cost HEADING 'Standard|Cost (RM)' FORMAT 999,990.00
COLUMN actual_avg_net_price HEADING 'Actual Avg Net|Price (RM)' FORMAT 999,990.00
COLUMN avg_monthly_units HEADING 'Avg Monthly|Units' FORMAT 999,990.00
COLUMN gross_profit HEADING 'Total Gross|Profit (RM)' FORMAT 999,999,990.00
COLUMN avg_monthly_gp HEADING 'Avg Monthly|GP (RM)' FORMAT 999,999,990.00
COLUMN margin_pct HEADING 'Gross|Margin %' FORMAT 990.00
COLUMN price_change_pct HEADING 'Price|Change %' FORMAT S990.00
COLUMN demand_change_pct HEADING 'Demand|Change %' FORMAT S990.00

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
        PD.productID,
        PD.standardSellingPrice,
        PD.standardUnitCost,
        PD.effective_start_date,
        PD.effective_end_date,
        PD.is_current_flag,
        GREATEST(PD.effective_start_date, DR.data_start) AS analysis_start_date,
        LEAST(PD.effective_end_date, DR.data_end) AS analysis_end_date
    FROM PRODUCT_DIM PD
    CROSS JOIN DATA_RANGE DR
    WHERE UPPER(PD.productID) = UPPER('&p_product_id')
      AND PD.effective_start_date <= DR.data_end
      AND PD.effective_end_date >= DR.data_start
),


VERSION_METRICS AS
(
    SELECT
        PV.productID,
        PV.standardSellingPrice,
        PV.standardUnitCost,
        PV.effective_start_date,
        PV.effective_end_date,
        PV.is_current_flag,
        ROUND(NVL(SUM(SF.netSalesAmount), 0) / NULLIF(NVL(SUM(SF.quantitySold), 0), 0), 2) AS actual_avg_net_price,
        ROUND(NVL(SUM(SF.quantitySold), 0) / NULLIF((PV.analysis_end_date - PV.analysis_start_date + 1) / 30.4375, 0), 2) AS avg_monthly_units,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0), 2) AS gross_profit,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0) / NULLIF((PV.analysis_end_date - PV.analysis_start_date + 1) / 30.4375, 0), 2) AS avg_monthly_gp,
        ROUND(NVL(SUM(SF.grossProfitAmount), 0) / NULLIF(NVL(SUM(SF.netSalesAmount), 0), 0) * 100, 2) AS margin_pct
    FROM PRODUCT_VERSIONS PV
    LEFT JOIN SALES_FACT SF ON SF.product_key = PV.product_key
    GROUP BY
        PV.productID,
        PV.standardSellingPrice,
        PV.standardUnitCost,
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
        LAG(VM.standardSellingPrice) OVER
        (
            PARTITION BY VM.productID
            ORDER BY VM.effective_start_date
        ) AS previous_price,
        LAG(VM.avg_monthly_units) OVER
        (
            PARTITION BY VM.productID
            ORDER BY VM.effective_start_date
        ) AS previous_monthly_units
    FROM VERSION_METRICS VM
)


SELECT
    CASE
        WHEN is_current_flag = 'Y'
        THEN TO_CHAR(effective_start_date, 'DD-MON-YY') || ' - CURRENT'
        ELSE TO_CHAR(effective_start_date, 'DD-MON-YY') || ' - ' ||
             TO_CHAR(effective_end_date, 'DD-MON-YY')
    END AS price_period,
    standardSellingPrice AS standard_price,
    standardUnitCost AS standard_cost,
    actual_avg_net_price,
    avg_monthly_units,
    gross_profit,
    avg_monthly_gp,
    margin_pct,
    CASE
        WHEN previous_price IS NULL OR previous_price = 0 THEN NULL
        ELSE ROUND((standardSellingPrice - previous_price) / previous_price * 100, 2)
    END AS price_change_pct,
    CASE
        WHEN previous_monthly_units IS NULL OR previous_monthly_units = 0 THEN NULL
        ELSE ROUND((avg_monthly_units - previous_monthly_units) / previous_monthly_units * 100, 2)
    END AS demand_change_pct
FROM VERSION_COMPARISON
ORDER BY effective_start_date;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_product_id
