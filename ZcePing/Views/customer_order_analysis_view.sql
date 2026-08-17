CREATE OR REPLACE VIEW VW_CUSTOMER_ORDER_ANALYSIS AS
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

    CASE
        WHEN cd.membershipJoinDate IS NULL THEN 'N/A'
        ELSE TO_CHAR(cd.membershipJoinDate, 'YYYY')
    END AS registration_cohort,

    CASE
        WHEN cd.membershipJoinDate IS NULL THEN NULL
        WHEN MONTHS_BETWEEN(dd.cal_date, cd.membershipJoinDate) < 0 THEN NULL
        WHEN MONTHS_BETWEEN(dd.cal_date, cd.membershipJoinDate) < 12 THEN '<1 YEAR'
        WHEN MONTHS_BETWEEN(dd.cal_date, cd.membershipJoinDate) < 36 THEN '1-2 YEARS'
        WHEN MONTHS_BETWEEN(dd.cal_date, cd.membershipJoinDate) < 60 THEN '3-4 YEARS'
        ELSE '5+ YEARS'
    END AS membership_tenure_band,

    CASE
        WHEN cd.dateOfBirth IS NULL THEN 'UNKNOWN'
        WHEN TRUNC(MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12) < 18 THEN '<18'
        WHEN TRUNC(MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12) < 26 THEN '18-25'
        WHEN TRUNC(MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12) < 36 THEN '26-35'
        WHEN TRUNC(MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12) < 46 THEN '36-45'
        WHEN TRUNC(MONTHS_BETWEEN(dd.cal_date, cd.dateOfBirth) / 12) < 56 THEN '46-55'
        ELSE '56+'
    END AS age_group,

    SUM(sf.netSalesAmount) AS order_value,
    SUM(sf.netSalesAmount) AS order_sales_amount

FROM sales_fact sf
JOIN customer_dim cd
    ON cd.customer_key = sf.customer_key
JOIN date_dim dd
    ON dd.date_key = sf.date_key
JOIN branch_dim bd
    ON bd.branch_key = sf.branch_key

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
    bd.branchName;