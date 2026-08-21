SET SQLBLANKLINES ON;
CREATE OR REPLACE VIEW VW_CUSTOMER_ORDER_ANALYSIS AS

WITH report_end AS (
    SELECT MAX(dd.cal_date) AS as_of_date
    FROM sales_fact sf
    JOIN date_dim dd
      ON dd.date_key = sf.date_key
)

SELECT
    sf.orderID,
    cd.customerID,
    cd.membershipTier,
    cd.gender,
    cd.dateOfBirth,
    cd.membershipJoinDate,
    sf.salesChannel,
    dd.cal_date,
    dd.cal_year,
    dd.cal_year_quarter,
    bd.branchID,
    bd.branchName,

    re.as_of_date AS report_end_date,

    CASE
        WHEN cd.membershipJoinDate IS NULL
        THEN 'N/A'
        ELSE TO_CHAR(cd.membershipJoinDate, 'YYYY')
    END AS registration_cohort,

    /* Fixed tenure as of the latest reporting date */
    CASE
        WHEN cd.membershipTier = 'NON_MEMBER'
             OR cd.membershipJoinDate IS NULL
        THEN 'NON_MEMBER'

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 12
        THEN '<1 YEAR'

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 36
        THEN '1-2 YEARS'

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 60
        THEN '3-4 YEARS'

        ELSE '5+ YEARS'
    END AS membership_tenure_band,

    /* Useful for correct chart sorting */
    CASE
        WHEN cd.membershipTier = 'NON_MEMBER'
             OR cd.membershipJoinDate IS NULL
        THEN 5

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 12
        THEN 1

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 36
        THEN 2

        WHEN MONTHS_BETWEEN(
                 re.as_of_date,
                 cd.membershipJoinDate
             ) < 60
        THEN 3

        ELSE 4
    END AS membership_tenure_sort,

    /* Fixed age as of report end */
    CASE
        WHEN cd.dateOfBirth IS NULL
        THEN 'UNKNOWN'

        WHEN FLOOR(
            MONTHS_BETWEEN(re.as_of_date, cd.dateOfBirth) / 12
        ) < 18
        THEN '<18'

        WHEN FLOOR(
            MONTHS_BETWEEN(re.as_of_date, cd.dateOfBirth) / 12
        ) < 26
        THEN '18-25'

        WHEN FLOOR(
            MONTHS_BETWEEN(re.as_of_date, cd.dateOfBirth) / 12
        ) < 36
        THEN '26-35'

        WHEN FLOOR(
            MONTHS_BETWEEN(re.as_of_date, cd.dateOfBirth) / 12
        ) < 46
        THEN '36-45'

        WHEN FLOOR(
            MONTHS_BETWEEN(re.as_of_date, cd.dateOfBirth) / 12
        ) < 56
        THEN '46-55'

        ELSE '56+'
    END AS age_group,

    /* One row represents one order */
    SUM(sf.netSalesAmount) AS order_value,

    SUM(sf.netSalesAmount) AS order_sales_amount

FROM sales_fact sf
JOIN customer_dim cd
  ON cd.customer_key = sf.customer_key
JOIN date_dim dd
  ON dd.date_key = sf.date_key
JOIN branch_dim bd
  ON bd.branch_key = sf.branch_key
CROSS JOIN report_end re

GROUP BY
    sf.orderID,
    cd.customerID,
    cd.membershipTier,
    cd.gender,
    cd.dateOfBirth,
    cd.membershipJoinDate,
    sf.salesChannel,
    dd.cal_date,
    dd.cal_year,
    dd.cal_year_quarter,
    bd.branchID,
    bd.branchName,
    re.as_of_date;