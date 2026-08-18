SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET LINESIZE 175
SET PAGESIZE 100
SET NEWPAGE 1
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12

ACCEPT p_year NUMBER PROMPT 'Enter report year (2020-2026): '

TTITLE CENTER 'STAFF SALARY VS BRANCH SALES AND PROFIT REPORT' SKIP 1 -
       CENTER 'REPORT YEAR: &p_year' SKIP 2

COLUMN month_no NOPRINT
COLUMN row_sort NOPRINT
COLUMN month_name HEADING 'Month' FORMAT A10
COLUMN branch_name HEADING 'Branch' FORMAT A18
COLUMN staff_id HEADING 'Staff ID' FORMAT A8
COLUMN staff_name HEADING 'Staff Name' FORMAT A22
COLUMN role HEADING 'Role' FORMAT A12
COLUMN salary_cost HEADING 'Salary Cost|(RM)' FORMAT 999,990.00
COLUMN net_sales HEADING 'Branch Sales|(RM)' FORMAT 999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN salary_gp_pct HEADING 'Salary /|GP %' FORMAT 990.00
COLUMN gp_after_salary HEADING 'GP After Salary|(RM)' FORMAT 999,999,990.00

BREAK ON month_name SKIP PAGE ON branch_name

WITH DATA_END AS
(
    SELECT MAX(DD.cal_date) AS max_date
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
),
MONTHS AS
(
    SELECT DISTINCT
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        DD.month_name,
        TRUNC(DD.cal_date,'MM') AS month_start,
        LAST_DAY(DD.cal_date) AS month_end
    FROM DATE_DIM DD
    CROSS JOIN DATA_END DE
    WHERE DD.cal_year = &p_year
      AND DD.cal_date <= DE.max_date
),
STAFF_MONTH_DETAIL AS
(
    SELECT
        M.month_no,
        M.month_name,
        BD.branchName AS branch_name,
        SD.staffID AS staff_id,
        SD.staffName AS staff_name,
        SD.role,
        ROUND(
            SD.monthlySalary *
            (
                LEAST(M.month_end,SD.effective_end_date,NVL(SD.resignedDate,M.month_end))
                - GREATEST(M.month_start,SD.effective_start_date,SD.hireDate) + 1
            ) /
            (M.month_end-M.month_start+1),
            2
        ) AS salary_cost
    FROM MONTHS M
    JOIN STAFF_DIM SD
      ON GREATEST(M.month_start,SD.effective_start_date,SD.hireDate)
         <= LEAST(M.month_end,SD.effective_end_date,NVL(SD.resignedDate,M.month_end))
    JOIN BRANCH_DIM BD ON BD.branchID = SD.branchID
    WHERE SD.staffID <> 'UNKNOWN'
),
BRANCH_SALARY AS
(
    SELECT
        month_no,
        month_name,
        branch_name,
        COUNT(DISTINCT staff_id) AS active_staff,
        ROUND(SUM(salary_cost),2) AS total_salary
    FROM STAFF_MONTH_DETAIL
    GROUP BY month_no,month_name,branch_name
),
BRANCH_SALES AS
(
    SELECT
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        BD.branchName AS branch_name,
        ROUND(SUM(SF.netSalesAmount),2) AS net_sales,
        ROUND(SUM(SF.grossProfitAmount),2) AS gross_profit
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    WHERE DD.cal_year = &p_year
    GROUP BY EXTRACT(MONTH FROM DD.cal_date),BD.branchName
),
REPORT_ROWS AS
(
    SELECT
        D.month_no,
        D.month_name,
        D.branch_name,
        1 AS row_sort,
        D.staff_id,
        D.staff_name,
        D.role,
        D.salary_cost,
        CAST(NULL AS NUMBER) AS net_sales,
        CAST(NULL AS NUMBER) AS gross_profit,
        CAST(NULL AS NUMBER) AS salary_gp_pct,
        CAST(NULL AS NUMBER) AS gp_after_salary
    FROM STAFF_MONTH_DETAIL D
    UNION ALL
    SELECT
        S.month_no,
        S.month_name,
        S.branch_name,
        2 AS row_sort,
        NULL AS staff_id,
        'BRANCH SUBTOTAL' AS staff_name,
        TO_CHAR(S.active_staff) || ' STAFF' AS role,
        S.total_salary AS salary_cost,
        NVL(B.net_sales,0) AS net_sales,
        NVL(B.gross_profit,0) AS gross_profit,
        ROUND(S.total_salary/NULLIF(B.gross_profit,0)*100,2) AS salary_gp_pct,
        ROUND(NVL(B.gross_profit,0)-S.total_salary,2) AS gp_after_salary
    FROM BRANCH_SALARY S
    LEFT JOIN BRANCH_SALES B
      ON B.month_no = S.month_no
     AND B.branch_name = S.branch_name
)
SELECT
    month_no,
    month_name,
    branch_name,
    row_sort,
    staff_id,
    staff_name,
    role,
    salary_cost,
    net_sales,
    gross_profit,
    salary_gp_pct,
    gp_after_salary
FROM REPORT_ROWS
ORDER BY month_no,branch_name,row_sort,staff_id;

CLEAR BREAKS

TTITLE CENTER 'STAFF SALARY VS BRANCH SALES AND PROFIT - YEARLY SUMMARY' SKIP 1 -
       CENTER 'REPORT YEAR: &p_year' SKIP 2

COLUMN branch_name HEADING 'Branch' FORMAT A18
COLUMN avg_active_staff HEADING 'Avg Active|Staff' FORMAT 990.00
COLUMN year_salary HEADING 'Total Salary|(RM)' FORMAT 999,999,990.00
COLUMN year_sales HEADING 'Net Sales|(RM)' FORMAT 999,999,990.00
COLUMN year_gp HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN year_salary_gp_pct HEADING 'Salary /|GP %' FORMAT 990.00
COLUMN year_gp_after_salary HEADING 'GP After Salary|(RM)' FORMAT 999,999,990.00

WITH DATA_END AS
(
    SELECT MAX(DD.cal_date) AS max_date
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
),
MONTHS AS
(
    SELECT DISTINCT
        EXTRACT(MONTH FROM DD.cal_date) AS month_no,
        TRUNC(DD.cal_date,'MM') AS month_start,
        LAST_DAY(DD.cal_date) AS month_end
    FROM DATE_DIM DD
    CROSS JOIN DATA_END DE
    WHERE DD.cal_year = &p_year
      AND DD.cal_date <= DE.max_date
),
STAFF_MONTH_DETAIL AS
(
    SELECT
        M.month_no,
        BD.branchName AS branch_name,
        SD.staffID AS staff_id,
        SD.monthlySalary *
        (
            LEAST(M.month_end,SD.effective_end_date,NVL(SD.resignedDate,M.month_end))
            - GREATEST(M.month_start,SD.effective_start_date,SD.hireDate) + 1
        ) /
        (M.month_end-M.month_start+1) AS salary_cost
    FROM MONTHS M
    JOIN STAFF_DIM SD
      ON GREATEST(M.month_start,SD.effective_start_date,SD.hireDate)
         <= LEAST(M.month_end,SD.effective_end_date,NVL(SD.resignedDate,M.month_end))
    JOIN BRANCH_DIM BD ON BD.branchID = SD.branchID
    WHERE SD.staffID <> 'UNKNOWN'
),
BRANCH_SALARY_MONTH AS
(
    SELECT
        month_no,
        branch_name,
        COUNT(DISTINCT staff_id) AS active_staff,
        SUM(salary_cost) AS salary_cost
    FROM STAFF_MONTH_DETAIL
    GROUP BY month_no,branch_name
),
BRANCH_SALES_YEAR AS
(
    SELECT
        BD.branchName AS branch_name,
        SUM(SF.netSalesAmount) AS net_sales,
        SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    WHERE DD.cal_year = &p_year
    GROUP BY BD.branchName
),
BRANCH_YEAR AS
(
    SELECT
        S.branch_name,
        ROUND(AVG(S.active_staff),2) AS avg_active_staff,
        ROUND(SUM(S.salary_cost),2) AS year_salary,
        ROUND(NVL(B.net_sales,0),2) AS year_sales,
        ROUND(NVL(B.gross_profit,0),2) AS year_gp,
        ROUND(SUM(S.salary_cost)/NULLIF(B.gross_profit,0)*100,2) AS year_salary_gp_pct,
        ROUND(NVL(B.gross_profit,0)-SUM(S.salary_cost),2) AS year_gp_after_salary
    FROM BRANCH_SALARY_MONTH S
    LEFT JOIN BRANCH_SALES_YEAR B ON B.branch_name = S.branch_name
    GROUP BY S.branch_name,B.net_sales,B.gross_profit
)
SELECT
    branch_name,
    avg_active_staff,
    year_salary,
    year_sales,
    year_gp,
    year_salary_gp_pct,
    year_gp_after_salary
FROM BRANCH_YEAR
ORDER BY year_gp DESC;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
UNDEFINE p_year
