SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON

CREATE OR REPLACE VIEW VW_RPT_SALES_GROWTH_SEASON AS
SELECT
    /* Date information */
    dd.date_key,
    dd.cal_date,
    dd.day_week,
    dd.day_num_month,
    dd.cal_week_year,
    dd.month_name,
    dd.cal_month_year,
    dd.cal_year_month,
    dd.cal_quarter,
    dd.cal_year_quarter,
    dd.cal_year,
    dd.holiday_ind,
    dd.weekday_ind,
    dd.festive_event,

    /* Useful derived seasonality labels */
    CASE
        WHEN dd.weekday_ind = 'Y' THEN 'WEEKDAY'
        ELSE 'WEEKEND'
    END AS day_type,

    CASE
        WHEN dd.holiday_ind = 'Y' THEN 'HOLIDAY'
        ELSE 'NON_HOLIDAY'
    END AS holiday_type,

    /* Branch information */
    bd.branch_key,
    bd.branchID,
    bd.branchName,
    bd.city,
    bd.state,

    /* Sales KPIs */
    COUNT(DISTINCT sf.orderID) AS total_orders,
    COUNT(sf.orderItemID) AS total_order_items,
    SUM(sf.quantitySold) AS total_units_sold,
    SUM(sf.grossSalesAmount) AS gross_sales_amount,
    SUM(sf.discountAmount) AS discount_amount,
    SUM(sf.netSalesAmount) AS net_sales_amount,
    SUM(sf.costAmount) AS cost_amount,
    SUM(sf.grossProfitAmount) AS gross_profit_amount

FROM SALES_FACT sf

JOIN DATE_DIM dd
    ON sf.date_key = dd.date_key

JOIN BRANCH_DIM bd
    ON sf.branch_key = bd.branch_key

GROUP BY
    dd.date_key,
    dd.cal_date,
    dd.day_week,
    dd.day_num_month,
    dd.cal_week_year,
    dd.month_name,
    dd.cal_month_year,
    dd.cal_year_month,
    dd.cal_quarter,
    dd.cal_year_quarter,
    dd.cal_year,
    dd.holiday_ind,
    dd.weekday_ind,
    dd.festive_event,
    bd.branch_key,
    bd.branchID,
    bd.branchName,
    bd.city,
    bd.state;