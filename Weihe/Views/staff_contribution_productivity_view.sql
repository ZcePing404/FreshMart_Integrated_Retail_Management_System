CREATE OR REPLACE VIEW VW_STAFF_PRODUCTIVITY_REPORT AS
WITH STAFF_MONTH AS
(
    SELECT
        DD.cal_year AS report_year,
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        DD.month_name,
        SD.staffID AS staff_id,
        SD.staffName AS staff_name,
        SD.role,
        BD.branchName AS branch_name,
        COUNT(DISTINCT SF.orderID) AS handled_orders,
        SUM(SF.netSalesAmount) AS handled_revenue,
        SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN STAFF_DIM SD
        ON SF.staff_key = SD.staff_key
    JOIN BRANCH_DIM BD
        ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD
        ON SF.date_key = DD.date_key
    WHERE SD.staffID <> 'UNKNOWN'
    GROUP BY
        DD.cal_year,
        EXTRACT(MONTH FROM DD.cal_date),
        DD.month_name,
        SD.staffID,
        SD.staffName,
        SD.role,
        BD.branchName
),
BRANCH_MONTH AS
(
    SELECT
        report_year,
        month_no,
        branch_name,
        SUM(handled_orders) AS branch_handled_orders
    FROM STAFF_MONTH
    GROUP BY
        report_year,
        month_no,
        branch_name
)
SELECT
    SM.report_year,
    SM.month_no,
    SM.month_name,
    SM.staff_id,
    SM.staff_name,
    SM.role,
    SM.branch_name,
    SM.handled_orders,
    ROUND(SM.handled_revenue,2) AS handled_revenue,
    ROUND(SM.gross_profit,2) AS gross_profit,
    ROUND(
        SM.handled_revenue /
        NULLIF(SM.handled_orders,0),
        2
    ) AS avg_order_value,
    ROUND(
        SM.handled_orders /
        NULLIF(BM.branch_handled_orders,0) * 100,
        2
    ) AS contribution_pct
FROM STAFF_MONTH SM
JOIN BRANCH_MONTH BM
    ON SM.report_year = BM.report_year
   AND SM.month_no = BM.month_no
   AND SM.branch_name = BM.branch_name;