CREATE OR REPLACE VIEW VW_STAFF_SALARY_ROLE AS
WITH SALES_MONTH AS
(
    SELECT DISTINCT DD.cal_year AS report_year,
           EXTRACT(MONTH FROM DD.cal_date) AS month_no,
           DD.month_name,
           TRUNC(DD.cal_date,'MM') AS month_start,
           BD.branchID AS branch_id,
           BD.branchName AS branch_name
    FROM SALES_FACT SF
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
)

SELECT S.report_year,
       S.month_no,
       S.month_name,
       S.month_start,
       S.branch_id,
       S.branch_name,
       SD.role AS staff_role,
       COUNT(DISTINCT SD.staffID) AS active_staff,
       ROUND(SUM(SD.monthlySalary *
           (LEAST(LAST_DAY(S.month_start),SD.effective_end_date,
                  NVL(SD.resignedDate,LAST_DAY(S.month_start))) -
            GREATEST(S.month_start,SD.effective_start_date,SD.hireDate) + 1) /
           (LAST_DAY(S.month_start)-S.month_start+1)),2) AS salary_cost
FROM SALES_MONTH S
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
       S.month_name,
       S.month_start,
       S.branch_id,
       S.branch_name,
       SD.role;