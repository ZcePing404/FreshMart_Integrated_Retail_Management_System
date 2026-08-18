
-- REPORT: STAFF SALES CONTRIBUTION AND PRODUCTIVITY


-- CONFIGURATION

SET SQLBLANKLINES ON
SET DEFINE ON
SET VERIFY OFF
SET FEEDBACK ON
SET HEADING ON
SET PAGESIZE 100
SET LINESIZE 160
SET TRIMSPOOL ON
SET TAB OFF
SET NUMWIDTH 12



-- USER INPUT


ACCEPT p_year NUMBER PROMPT 'Enter report year (2020-2026): '



-- REPORT TITLE


TTITLE CENTER 'STAFF SALES CONTRIBUTION AND PRODUCTIVITY REPORT' SKIP 1 -
       CENTER 'REPORT YEAR: &p_year' SKIP 2



-- COLUMN FORMATTING


COLUMN month_no NOPRINT
COLUMN month_name HEADING 'Month' FORMAT A10
COLUMN staff_id HEADING 'Staff|ID' FORMAT A7
COLUMN staff_name HEADING 'Staff Name' FORMAT A20
COLUMN role HEADING 'Role' FORMAT A12
COLUMN branch_name HEADING 'Branch' FORMAT A18
COLUMN handled_orders HEADING 'Handled|Orders' FORMAT 999,999
COLUMN handled_revenue HEADING 'Revenue|(RM)' FORMAT 999,999,990.00
COLUMN gross_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN avg_order_value HEADING 'Average Order|Value (RM)' FORMAT 999,990.00
COLUMN contribution_pct HEADING 'Branch Order|Contribution %' FORMAT 990.00

COLUMN year_staff_id HEADING 'Staff|ID' FORMAT A7
COLUMN year_staff_name HEADING 'Staff Name' FORMAT A20
COLUMN year_handled_orders HEADING 'Handled|Orders' FORMAT 999,999
COLUMN year_revenue HEADING 'Revenue|(RM)' FORMAT 999,999,990.00
COLUMN year_gross_profit HEADING 'Gross Profit|(RM)' FORMAT 999,999,990.00
COLUMN year_avg_order_value HEADING 'Average Order|Value (RM)' FORMAT 999,990.00
COLUMN year_contribution_pct HEADING 'Year|Contribution %' FORMAT 990.00

BREAK ON month_name SKIP PAGE -
      ON branch_name -
      ON role

-- STAFF MONTHLY SALES AGGREGATION


WITH STAFF_MONTH AS 
(
    SELECT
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
    JOIN STAFF_DIM SD ON SF.staff_key = SD.staff_key
    JOIN BRANCH_DIM BD ON SF.branch_key = BD.branch_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year
        AND SD.staffID <> 'UNKNOWN'
    GROUP BY
        EXTRACT(MONTH FROM DD.cal_date),
        DD.month_name,
        SD.staffID,
        SD.staffName,
        SD.role,
        BD.branchName
),



-- MONTHLY BRANCH SALES

BRANCH_MONTH AS
(
    SELECT
        month_no,
        branch_name,
        SUM(handled_orders) AS branch_handled_orders
    FROM STAFF_MONTH
    GROUP BY
        month_no,
        branch_name
),



-- CALCULATE PRODUCTIVITY MEASURES

STAFF_METRICS AS
(
    SELECT
        SM.month_no,
        SM.month_name,
        SM.staff_id,
        SM.staff_name,
        SM.role,
        SM.branch_name,
        SM.handled_orders,
        ROUND(SM.handled_revenue, 2) AS handled_revenue,
        ROUND(SM.gross_profit, 2) AS gross_profit,
        ROUND(SM.handled_revenue / NULLIF(SM.handled_orders, 0), 2) AS avg_order_value,
        ROUND(SM.handled_orders / NULLIF(BM.branch_handled_orders, 0) * 100, 2) AS contribution_pct
    FROM STAFF_MONTH SM
    JOIN BRANCH_MONTH BM ON SM.month_no = BM.month_no
       AND SM.branch_name = BM.branch_name
)



-- MONTHLY REPORT

SELECT
    month_no,
    month_name,
    staff_id,
    staff_name,
    role,
    branch_name,
    handled_orders,
    handled_revenue,
    gross_profit,
    avg_order_value,
    contribution_pct
FROM STAFF_METRICS
ORDER BY
    month_no,
    branch_name,
    role,
    contribution_pct DESC,
    staff_id;




-- YEARLY STAFF CONTRIBUTION AND PRODUCTIVITY SUMMARY


WITH YEAR_STAFF AS
(
    SELECT
        SD.staffID AS year_staff_id,
        MAX(SD.staffName) AS year_staff_name,
        COUNT(DISTINCT SF.orderID) AS year_handled_orders,
        SUM(SF.netSalesAmount) AS year_revenue,
        SUM(SF.grossProfitAmount) AS year_gross_profit
    FROM SALES_FACT SF
    JOIN STAFF_DIM SD ON SF.staff_key = SD.staff_key
    JOIN DATE_DIM DD ON SF.date_key = DD.date_key
    WHERE DD.cal_year = &p_year AND SD.staffID <> 'UNKNOWN'
    GROUP BY
        SD.staffID
),

YEAR_TOTAL AS
(
    SELECT
        SUM(year_handled_orders) AS total_year_orders
    FROM YEAR_STAFF
)

-- FINAL YEARLY STAFF SUMMARY

SELECT
    YS.year_staff_id,
    YS.year_staff_name,
    YS.year_handled_orders,
    ROUND(YS.year_revenue, 2) AS year_revenue,
    ROUND(YS.year_gross_profit, 2) AS year_gross_profit,
    ROUND(YS.year_revenue / NULLIF(YS.year_handled_orders, 0), 2) AS year_avg_order_value,
    ROUND(YS.year_handled_orders / NULLIF(YT.total_year_orders, 0) * 100, 2) AS year_contribution_pct
FROM YEAR_STAFF YS
CROSS JOIN YEAR_TOTAL YT
ORDER BY YS.year_handled_orders DESC;

TTITLE OFF

CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES

UNDEFINE p_year