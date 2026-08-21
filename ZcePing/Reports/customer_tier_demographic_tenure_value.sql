SET PAGESIZE 40
SET LINESIZE 150
SET VERIFY OFF
SET FEEDBACK ON
SET ECHO OFF
SET TAB OFF
SET DEFINE ON
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES
TTITLE OFF

ACCEPT p_start_year CHAR PROMPT 'Enter start year (e.g. 2020): '
ACCEPT p_end_year   CHAR PROMPT 'Enter end year (e.g. 2026): '

COLUMN run_dt NOPRINT NEW_VALUE run_dt
SELECT TO_CHAR(SYSDATE,'DD-MON-YY') AS run_dt FROM dual;

COLUMN title_start_year NOPRINT NEW_VALUE title_start_year
COLUMN title_end_year NOPRINT NEW_VALUE title_end_year
SELECT TO_CHAR('&p_start_year','FM9999') AS title_start_year,
       TO_CHAR('&p_end_year','FM9999') AS title_end_year
FROM dual;

-- ============================================================
-- MAIN REPORT
-- Customer tier + fixed tenure band
--
-- IMPORTANT:
-- Tenure is classified ONCE using the latest transaction date
-- available inside the selected report period.
--
-- Example:
-- Joined in 2020, report ends in 2026 -> customer is classified
-- as 5+ YEARS for ALL selected 2020-2026 transactions.
-- Therefore the same customer does not appear in multiple
-- tenure bands and the CUSTOMER total can be summed correctly.
-- ============================================================

COLUMN membership_tier HEADING 'MEMBERSHIP|TIER' FORMAT A12
COLUMN tenure_band HEADING 'TENURE BAND' FORMAT A14
COLUMN customers HEADING 'CUSTOMERS' FORMAT 999,999
COLUMN orders HEADING 'ORDERS' FORMAT 999,999
COLUMN order_freq HEADING 'ORDERS / CUSTOMER' FORMAT 990.00
COLUMN aov HEADING 'AOV (RM)' FORMAT 999,990.99
COLUMN net_sales HEADING 'NET SALES (RM)' FORMAT 999,999,990.99
COLUMN sales_share_pct HEADING 'SALES SHARE (%)' FORMAT 990.0
COLUMN top_category HEADING 'TOP CATEGORY' FORMAT A20
COLUMN top_branch HEADING 'TOP BRANCH' FORMAT A20

BREAK ON membership_tier SKIP 1 ON REPORT
COMPUTE SUM LABEL 'TOTAL' OF customers orders net_sales ON REPORT

TTITLE ON
TTITLE LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'CUSTOMER TIER, DEMOGRAPHIC AND TENURE VALUE ANALYSIS (&title_start_year-&title_end_year)' SKIP 1 -
       LEFT '+----------------------------------------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 999 SQL.PNO SKIP 2

WITH report_end AS (
    SELECT MAX(dd.cal_date) AS as_of_date
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    WHERE dd.cal_year BETWEEN &p_start_year AND &p_end_year
),
base AS (
    SELECT cd.customerID,
           cd.membershipTier,
           cd.gender,
           cd.dateOfBirth,
           cd.membershipJoinDate,
           dd.cal_date,
           dd.cal_year,
           sf.orderID,
           sf.salesChannel,
           sf.netSalesAmount,
           pd.categoryName,
           bd.branchName,
           CASE
               WHEN cd.membershipTier = 'NON_MEMBER'
                    OR cd.membershipJoinDate IS NULL
               THEN 'NON_MEMBER'
               WHEN MONTHS_BETWEEN(re.as_of_date, cd.membershipJoinDate) < 12
               THEN '<1 YEAR'
               WHEN MONTHS_BETWEEN(re.as_of_date, cd.membershipJoinDate) < 36
               THEN '1-2 YEARS'
               WHEN MONTHS_BETWEEN(re.as_of_date, cd.membershipJoinDate) < 60
               THEN '3-4 YEARS'
               ELSE '5+ YEARS'
           END AS tenure_band
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    JOIN customer_dim cd
      ON cd.customer_key = sf.customer_key
    JOIN product_dim pd
      ON pd.product_key = sf.product_key
    JOIN branch_dim bd
      ON bd.branch_key = sf.branch_key
    CROSS JOIN report_end re
    WHERE dd.cal_year BETWEEN &p_start_year AND &p_end_year
),
segment_summary AS (
    SELECT membershipTier,
           tenure_band,
           COUNT(DISTINCT customerID) AS customers,
           COUNT(DISTINCT orderID) AS orders,
           ROUND(
               COUNT(DISTINCT orderID)
               / NULLIF(COUNT(DISTINCT customerID), 0),
               2
           ) AS order_freq,
           ROUND(
               SUM(netSalesAmount)
               / NULLIF(COUNT(DISTINCT orderID), 0),
               2
           ) AS aov,
           SUM(netSalesAmount) AS net_sales
    FROM base
    GROUP BY membershipTier, tenure_band
),
category_sales AS (
    SELECT membershipTier,
           tenure_band,
           categoryName,
           SUM(netSalesAmount) AS sales,
           ROW_NUMBER() OVER (
               PARTITION BY membershipTier, tenure_band
               ORDER BY SUM(netSalesAmount) DESC, categoryName
           ) AS rn
    FROM base
    GROUP BY membershipTier, tenure_band, categoryName
),
branch_sales AS (
    SELECT membershipTier,
           tenure_band,
           branchName,
           SUM(netSalesAmount) AS sales,
           ROW_NUMBER() OVER (
               PARTITION BY membershipTier, tenure_band
               ORDER BY SUM(netSalesAmount) DESC, branchName
           ) AS rn
    FROM base
    GROUP BY membershipTier, tenure_band, branchName
)
SELECT ss.membershipTier AS membership_tier,
       ss.tenure_band,
       ss.customers,
       ss.orders,
       ss.order_freq,
       ss.aov,
       ss.net_sales,
       ROUND(
           ss.net_sales
           / NULLIF(SUM(ss.net_sales) OVER (), 0)
           * 100,
           1
       ) AS sales_share_pct,
       cs.categoryName AS top_category,
       bs.branchName AS top_branch
FROM segment_summary ss
LEFT JOIN category_sales cs
       ON cs.membershipTier = ss.membershipTier
      AND cs.tenure_band = ss.tenure_band
      AND cs.rn = 1
LEFT JOIN branch_sales bs
       ON bs.membershipTier = ss.membershipTier
      AND bs.tenure_band = ss.tenure_band
      AND bs.rn = 1
ORDER BY CASE ss.membershipTier
             WHEN 'PLATINUM'   THEN 1
             WHEN 'GOLD'       THEN 2
             WHEN 'SILVER'     THEN 3
             WHEN 'NON_MEMBER' THEN 4
             ELSE 5
         END,
         CASE ss.tenure_band
             WHEN '<1 YEAR'    THEN 1
             WHEN '1-2 YEARS'  THEN 2
             WHEN '3-4 YEARS'  THEN 3
             WHEN '5+ YEARS'   THEN 4
             WHEN 'NON_MEMBER' THEN 5
             ELSE 6
         END;

PROMPT
PROMPT ============================================================
PROMPT DEMOGRAPHIC DRILL-DOWN FOR ONE MEMBERSHIP TIER
PROMPT ============================================================

ACCEPT p_tier CHAR PROMPT 'Enter tier (NON_MEMBER / SILVER / GOLD / PLATINUM): '

CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES

SET LINESIZE 120

COLUMN age_group HEADING 'AGE GROUP' FORMAT A10
COLUMN gender HEADING 'GENDER' FORMAT A10
COLUMN customers HEADING 'CUSTOMERS' FORMAT 999,999
COLUMN orders_per_customer HEADING 'ORDERS / CUSTOMER' FORMAT 990.00
COLUMN aov HEADING 'AOV (RM)' FORMAT 999,990.99
COLUMN net_sales HEADING 'NET SALES (RM)' FORMAT 999,999,990.99
COLUMN tier_share_pct HEADING 'TIER SALES SHARE (%)' FORMAT 990.0
COLUMN top_channel HEADING 'TOP CHANNEL' FORMAT A14

BREAK ON age_group SKIP 1 ON REPORT
COMPUTE SUM LABEL 'TOTAL' OF net_sales ON REPORT

TTITLE LEFT '+----------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       CENTER 'DEMOGRAPHIC DRILL-DOWN - &p_tier TIER (&title_start_year-&title_end_year)' SKIP 1 -
       LEFT '+----------------------------------------------------------------------------------------------------------------------+' SKIP 1 -
       LEFT 'DATE: &run_dt' RIGHT 'PAGE:' FORMAT 999 SQL.PNO SKIP 2

-- ============================================================
-- DRILL-DOWN REPORT
-- Age group is calculated at the TRANSACTION DATE.
--
-- Example:
-- A customer aged 17 in 2020 and 23 in 2026 contributes 2020
-- transactions to <18 and later transactions to 18-25.
-- This matches historical demographic/channel analysis.
--
-- IMPORTANT:
-- Because one customer can cross an age-band boundary during
-- the selected period, CUSTOMER counts across age groups must
-- NOT be added together. Therefore only NET SALES is totalled
-- at the bottom of this drill-down report.
-- ============================================================

WITH base AS (
    SELECT cd.customerID,
           cd.membershipTier,
           cd.gender,
           dd.cal_date,
           sf.orderID,
           sf.salesChannel,
           sf.netSalesAmount,
           CASE
               WHEN FLOOR(
                        MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12
                    ) < 18
               THEN '<18'
               WHEN FLOOR(
                        MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12
                    ) < 26
               THEN '18-25'
               WHEN FLOOR(
                        MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12
                    ) < 36
               THEN '26-35'
               WHEN FLOOR(
                        MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12
                    ) < 46
               THEN '36-45'
               WHEN FLOOR(
                        MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12
                    ) < 56
               THEN '46-55'
               ELSE '56+'
           END AS age_group
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
    JOIN customer_dim cd
      ON cd.customer_key = sf.customer_key
    WHERE dd.cal_year BETWEEN &p_start_year AND &p_end_year
      AND UPPER(cd.membershipTier) = UPPER('&p_tier')
),
summary AS (
    SELECT age_group,
           gender,
           COUNT(DISTINCT customerID) AS customers,
           COUNT(DISTINCT orderID) AS orders,
           ROUND(
               COUNT(DISTINCT orderID)
               / NULLIF(COUNT(DISTINCT customerID), 0),
               2
           ) AS orders_per_customer,
           ROUND(
               SUM(netSalesAmount)
               / NULLIF(COUNT(DISTINCT orderID), 0),
               2
           ) AS aov,
           SUM(netSalesAmount) AS net_sales
    FROM base
    GROUP BY age_group, gender
),
channel_rank AS (
    SELECT age_group,
           gender,
           salesChannel,
           SUM(netSalesAmount) AS sales,
           ROW_NUMBER() OVER (
               PARTITION BY age_group, gender
               ORDER BY SUM(netSalesAmount) DESC, salesChannel
           ) AS rn
    FROM base
    GROUP BY age_group, gender, salesChannel
)
SELECT s.age_group,
       s.gender,
       s.customers,
       s.orders_per_customer,
       s.aov,
       s.net_sales,
       ROUND(
           s.net_sales
           / NULLIF(SUM(s.net_sales) OVER (), 0)
           * 100,
           1
       ) AS tier_share_pct,
       cr.salesChannel AS top_channel
FROM summary s
LEFT JOIN channel_rank cr
       ON cr.age_group = s.age_group
      AND cr.gender = s.gender
      AND cr.rn = 1
ORDER BY CASE s.age_group
             WHEN '<18'   THEN 1
             WHEN '18-25' THEN 2
             WHEN '26-35' THEN 3
             WHEN '36-45' THEN 4
             WHEN '46-55' THEN 5
             WHEN '56+'   THEN 6
             ELSE 7
         END,
         CASE UPPER(s.gender)
             WHEN 'FEMALE' THEN 1
             WHEN 'MALE'   THEN 2
             WHEN 'OTHER'  THEN 3
             ELSE 4
         END;

TTITLE OFF
CLEAR COLUMNS
CLEAR BREAKS
CLEAR COMPUTES

UNDEFINE p_start_year
UNDEFINE p_end_year
UNDEFINE p_tier

SET VERIFY ON

PROMPT
PROMPT Report complete.