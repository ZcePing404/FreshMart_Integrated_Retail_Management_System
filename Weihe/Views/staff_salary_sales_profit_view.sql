CREATE OR REPLACE VIEW VW_STAFF_SALARY_PROFIT AS
WITH DATA_END AS
(
    SELECT
        DD.cal_year AS report_year,
        MAX(DD.cal_date) AS max_date
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    GROUP BY DD.cal_year
),

MONTHS AS
(
    SELECT DISTINCT
        DD.cal_year AS report_year,
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        DD.month_name,
        TRUNC(DD.cal_date, 'MM') AS month_start,
        LAST_DAY(DD.cal_date) AS month_end
    FROM DATE_DIM DD
    JOIN DATA_END DE ON DE.report_year = DD.cal_year
    WHERE DD.cal_date <= DE.max_date
),

STAFF_MONTH_DETAIL AS
(
    SELECT
        M.report_year,
        M.month_no,
        M.month_name,
        M.month_start,
        BD.branchID AS branch_id,
        BD.branchName AS branch_name,
        SD.staffID AS staff_id,
        SD.staffName AS staff_name,
        SD.role,
        ROUND(SD.monthlySalary * (LEAST(M.month_end, SD.effective_end_date, NVL(SD.resignedDate, M.month_end)) -
            GREATEST(M.month_start, SD.effective_start_date, SD.hireDate) + 1) / (M.month_end - M.month_start + 1), 2) AS salary_cost
    FROM MONTHS M
    JOIN STAFF_DIM SD ON GREATEST(M.month_start, SD.effective_start_date, SD.hireDate) <= LEAST(M.month_end, SD.effective_end_date, NVL(SD.resignedDate, M.month_end))
    JOIN BRANCH_DIM BD ON BD.branchID = SD.branchID
    WHERE SD.staffID <> 'UNKNOWN'
),

BRANCH_SALARY AS
(
    SELECT
        report_year,
        month_no,
        month_name,
        month_start,
        branch_id,
        branch_name,
        COUNT(DISTINCT staff_id) AS active_staff,
        ROUND(SUM(salary_cost), 2) AS total_salary
    FROM STAFF_MONTH_DETAIL
    GROUP BY
        report_year,
        month_no,
        month_name,
        month_start,
        branch_id,
        branch_name
),

BRANCH_SALES AS
(
    SELECT
        DD.cal_year AS report_year,
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        BD.branchID AS branch_id,
        ROUND(SUM(SF.netSalesAmount), 2) AS net_sales,
        ROUND(SUM(SF.grossProfitAmount), 2) AS gross_profit
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    GROUP BY
        DD.cal_year,
        EXTRACT(MONTH FROM DD.cal_date),
        BD.branchID
)

SELECT
    S.report_year,
    S.month_no,
    S.month_name,
    S.month_start,
    S.branch_id,
    S.branch_name,
    S.active_staff,
    S.total_salary,
    ROUND(NVL(B.net_sales, 0), 2) AS net_sales,
    ROUND(NVL(B.gross_profit, 0), 2) AS gross_profit,
    ROUND((NVL(B.gross_profit, 0) - S.total_salary) / NULLIF(S.total_salary, 0) * 100, 2) AS gp_return_on_salary_pct,
    ROUND(NVL(B.gross_profit, 0) - S.total_salary, 2) AS gp_after_salary
FROM BRANCH_SALARY S
LEFT JOIN BRANCH_SALES B ON B.report_year = S.report_year
   AND B.month_no = S.month_no
   AND B.branch_id = S.branch_id;