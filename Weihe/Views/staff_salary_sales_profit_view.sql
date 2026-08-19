CREATE OR REPLACE VIEW VW_STAFF_SALARY_PROFIT AS
WITH SALES_MONTH AS
(
    SELECT DD.cal_year AS report_year,
           EXTRACT(MONTH FROM DD.cal_date) AS month_no,
           DD.month_name,
           TRUNC(DD.cal_date,'MM') AS month_start,
           BD.branchID AS branch_id,
           MAX(BD.branchName) AS branch_name,
           SUM(SF.netSalesAmount) AS net_sales,
           SUM(SF.grossProfitAmount) AS gross_profit
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    GROUP BY 
        DD.cal_year,EXTRACT(MONTH FROM DD.cal_date),
        DD.month_name,TRUNC(DD.cal_date,'MM'),
        BD.branchID
),

SALARY_MONTH AS
(
    SELECT S.report_year,
           S.month_no,
           S.branch_id,
           COUNT(DISTINCT SD.staffID) AS active_staff,
           ROUND(SUM(SD.monthlySalary *
               (LEAST(LAST_DAY(S.month_start),SD.effective_end_date,
                      NVL(SD.resignedDate,LAST_DAY(S.month_start))) -
                GREATEST(S.month_start,SD.effective_start_date,SD.hireDate) + 1) /
               (LAST_DAY(S.month_start)-S.month_start+1)),2) AS total_salary
    FROM (SELECT DISTINCT report_year,month_no,month_start,branch_id
          FROM SALES_MONTH) S
    JOIN STAFF_DIM SD
      ON SD.branchID = S.branch_id
     AND SD.effective_start_date <= LAST_DAY(S.month_start)
     AND SD.effective_end_date >= S.month_start
     AND SD.hireDate <= LAST_DAY(S.month_start)
     AND (SD.resignedDate IS NULL OR SD.resignedDate >= S.month_start)
    WHERE SD.staffID <> 'UNKNOWN'
    GROUP BY 
        S.report_year,
        S.month_no,
        S.branch_id
)

SELECT S.report_year,
       S.month_no,
       S.month_name,
       S.month_start,
       S.branch_id,
       S.branch_name,
       NVL(M.active_staff,0) AS active_staff,
       NVL(M.total_salary,0) AS total_salary,
       ROUND(S.net_sales,2) AS net_sales,
       ROUND(S.gross_profit,2) AS gross_profit,
       ROUND((S.gross_profit-NVL(M.total_salary,0)) / NULLIF(M.total_salary,0)*100,2) AS gp_return_on_salary_pct,
       ROUND(S.gross_profit-NVL(M.total_salary,0),2) AS gp_after_salary
FROM SALES_MONTH S
LEFT JOIN SALARY_MONTH M ON M.report_year = S.report_year
 AND M.month_no = S.month_no
 AND M.branch_id = S.branch_id;