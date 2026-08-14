SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
SET VERIFY OFF
SET PAGESIZE 200
SET LINESIZE 220
SET TIMING ON
WHENEVER SQLERROR CONTINUE NONE

PROMPT
PROMPT ============================================================
PROMPT INCREMENTAL ETL EXECUTION
PROMPT ============================================================

-- ============================================================
-- 0. PREPARE: Ensure NO_PROMO row exists in PROMOTION_DIM
-- ============================================================
PROMPT
PROMPT ============================================================
PROMPT 0. ENSURING NO_PROMO ROW IN PROMOTION_DIM
PROMPT ============================================================
INSERT INTO PROMOTION_DIM (
    promotion_key, promotionID, promotionName, promotionType,
    discountValue, startDate, endDate, campaignChannel, budgetAmount
)
SELECT 0, 'NO_PROMO', 'No Promotion', 'FIXED_AMOUNT',
       0, DATE '1900-01-01', DATE '9999-12-31', 'ALL', 0
FROM dual
WHERE NOT EXISTS (SELECT 1 FROM PROMOTION_DIM WHERE promotion_key = 0);
COMMIT;

-- ============================================================
-- 1. PRE-CHECK: PROCEDURE STATUS
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 1. PROCEDURE STATUS BEFORE INCREMENTAL ETL
PROMPT ============================================================

COLUMN object_name FORMAT A28
COLUMN status FORMAT A10

SELECT
    object_name,
    status
FROM user_objects
WHERE object_type = 'PROCEDURE'
  AND object_name IN (
        'PR_INCREMENTAL_CUSTOMER',
        'PR_INCREMENTAL_STAFF',
        'PR_INCREMENTAL_PRODUCT',
        'PR_INCREMENTAL_BRANCH',
        'PR_INCREMENTAL_SUPPLIER',
        'PR_INCREMENTAL_ETL'
  )
ORDER BY object_name;


-- ============================================================
-- 2. PRE-CHECK: OLAP ROW COUNTS BEFORE INCREMENTAL ETL
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 2. OLAP ROW COUNTS BEFORE INCREMENTAL ETL
PROMPT ============================================================

COLUMN table_name FORMAT A28
COLUMN row_count FORMAT 999999999

SELECT 'DATE_DIM' table_name, COUNT(*) row_count FROM DATE_DIM
UNION ALL
SELECT 'CUSTOMER_DIM', COUNT(*) FROM CUSTOMER_DIM
UNION ALL
SELECT 'BRANCH_DIM', COUNT(*) FROM BRANCH_DIM
UNION ALL
SELECT 'STAFF_DIM', COUNT(*) FROM STAFF_DIM
UNION ALL
SELECT 'PRODUCT_DIM', COUNT(*) FROM PRODUCT_DIM
UNION ALL
SELECT 'PROMOTION_DIM', COUNT(*) FROM PROMOTION_DIM
UNION ALL
SELECT 'SUPPLIER_DIM', COUNT(*) FROM SUPPLIER_DIM
UNION ALL
SELECT 'SALES_FACT', COUNT(*) FROM SALES_FACT
UNION ALL
SELECT 'PURCHASE_FACT', COUNT(*) FROM PURCHASE_FACT
UNION ALL
SELECT 'INVENTORY_FACT', COUNT(*) FROM INVENTORY_FACT
UNION ALL
SELECT 'PRODUCT_RATING_FACT', COUNT(*) FROM PRODUCT_RATING_FACT
UNION ALL
SELECT 'RETURN_FACT', COUNT(*) FROM RETURN_FACT;


-- ============================================================
-- 3. SOURCE VIEW ROW COUNTS (Total after initial + subsequent)
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 3. SOURCE VIEW ROW COUNTS (TOTAL)
PROMPT ============================================================

COLUMN view_name FORMAT A24
COLUMN row_count FORMAT 999999999

SELECT 'VW_CUSTOMER' view_name, COUNT(*) row_count FROM VW_CUSTOMER
UNION ALL
SELECT 'VW_BRANCH', COUNT(*) FROM VW_BRANCH
UNION ALL
SELECT 'VW_STAFF', COUNT(*) FROM VW_STAFF
UNION ALL
SELECT 'VW_PRODUCT', COUNT(*) FROM VW_PRODUCT
UNION ALL
SELECT 'VW_PROMOTION', COUNT(*) FROM VW_PROMOTION
UNION ALL
SELECT 'VW_SUPPLIER', COUNT(*) FROM VW_SUPPLIER
UNION ALL
SELECT 'VW_SALES', COUNT(*) FROM VW_SALES
UNION ALL
SELECT 'VW_PURCHASE', COUNT(*) FROM VW_PURCHASE
UNION ALL
SELECT 'VW_INVENTORY', COUNT(*) FROM VW_INVENTORY
UNION ALL
SELECT 'VW_RATING', COUNT(*) FROM VW_RATING
UNION ALL
SELECT 'VW_RETURN', COUNT(*) FROM VW_RETURN;


-- ============================================================
-- 4. EXECUTE THE MASTER INCREMENTAL ETL PROCEDURE
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 4. EXECUTING PR_INCREMENTAL_ETL
PROMPT ============================================================

EXEC PR_INCREMENTAL_ETL;


-- ============================================================
-- 5. OLAP ROW COUNTS AFTER INCREMENTAL ETL
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 5. OLAP ROW COUNTS AFTER INCREMENTAL ETL
PROMPT ============================================================

SELECT 'DATE_DIM' table_name, COUNT(*) row_count FROM DATE_DIM
UNION ALL
SELECT 'CUSTOMER_DIM', COUNT(*) FROM CUSTOMER_DIM
UNION ALL
SELECT 'BRANCH_DIM', COUNT(*) FROM BRANCH_DIM
UNION ALL
SELECT 'STAFF_DIM', COUNT(*) FROM STAFF_DIM
UNION ALL
SELECT 'PRODUCT_DIM', COUNT(*) FROM PRODUCT_DIM
UNION ALL
SELECT 'PROMOTION_DIM', COUNT(*) FROM PROMOTION_DIM
UNION ALL
SELECT 'SUPPLIER_DIM', COUNT(*) FROM SUPPLIER_DIM
UNION ALL
SELECT 'SALES_FACT', COUNT(*) FROM SALES_FACT
UNION ALL
SELECT 'PURCHASE_FACT', COUNT(*) FROM PURCHASE_FACT
UNION ALL
SELECT 'INVENTORY_FACT', COUNT(*) FROM INVENTORY_FACT
UNION ALL
SELECT 'PRODUCT_RATING_FACT', COUNT(*) FROM PRODUCT_RATING_FACT
UNION ALL
SELECT 'RETURN_FACT', COUNT(*) FROM RETURN_FACT;


-- ============================================================
-- 6. DIMENSION RECONCILIATION
--    After incremental, counts reflect SCD history.
--    Compare expected counts based on source views + special rows.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 6. DIMENSION RECONCILIATION
PROMPT ============================================================

COLUMN check_name FORMAT A34
COLUMN source_rows FORMAT 999999999
COLUMN target_rows FORMAT 999999999
COLUMN result FORMAT A8

-- For SCD2 dimensions, we compare DISTINCT business keys
WITH src AS (
    SELECT 'CUSTOMER' dim, COUNT(DISTINCT customerID) cnt FROM VW_CUSTOMER UNION ALL
    SELECT 'BRANCH', COUNT(*) FROM VW_BRANCH UNION ALL
    SELECT 'STAFF', COUNT(DISTINCT staffID) FROM VW_STAFF UNION ALL
    SELECT 'PRODUCT', COUNT(DISTINCT productID) FROM VW_PRODUCT UNION ALL
    SELECT 'PROMOTION', COUNT(DISTINCT promotionID) FROM VW_PROMOTION UNION ALL
    SELECT 'SUPPLIER', COUNT(DISTINCT supplierID) FROM VW_SUPPLIER
),
tgt AS (
    SELECT 'CUSTOMER' dim, COUNT(DISTINCT customerID) cnt FROM CUSTOMER_DIM UNION ALL
    SELECT 'BRANCH', COUNT(DISTINCT branchID) FROM BRANCH_DIM UNION ALL
    SELECT 'STAFF', COUNT(DISTINCT staffID) - 1 cnt FROM STAFF_DIM WHERE staffID != 'UNKNOWN' UNION ALL
    SELECT 'PRODUCT', COUNT(DISTINCT productID) FROM PRODUCT_DIM UNION ALL
    SELECT 'PROMOTION', COUNT(DISTINCT promotionID) FROM PROMOTION_DIM UNION ALL
    SELECT 'SUPPLIER', COUNT(DISTINCT supplierID) FROM SUPPLIER_DIM
)
SELECT
    src.dim || ' (distinct keys)' check_name,
    src.cnt source_rows,
    tgt.cnt target_rows,
    CASE WHEN src.cnt = tgt.cnt THEN 'PASS' ELSE 'FAIL' END result
FROM src
JOIN tgt ON src.dim = tgt.dim
ORDER BY src.dim;

SELECT
    'STAFF (current only)' check_name,
    (SELECT COUNT(DISTINCT staffID) FROM VW_STAFF) source_rows,
    (SELECT COUNT(DISTINCT staffID) FROM STAFF_DIM WHERE is_current_flag = 'Y' AND staffID != 'UNKNOWN') target_rows,
    CASE
        WHEN (SELECT COUNT(DISTINCT staffID) FROM VW_STAFF)
           = (SELECT COUNT(DISTINCT staffID) FROM STAFF_DIM WHERE is_current_flag = 'Y' AND staffID != 'UNKNOWN')
        THEN 'PASS' ELSE 'FAIL'
    END result
FROM dual

UNION ALL

SELECT
    'PROMOTION (excluding NO_PROMO)',
    (SELECT COUNT(DISTINCT promotionID) FROM VW_PROMOTION),
    (SELECT COUNT(DISTINCT promotionID) FROM PROMOTION_DIM WHERE promotionID != 'NO_PROMO'),
    CASE
        WHEN (SELECT COUNT(DISTINCT promotionID) FROM VW_PROMOTION)
           = (SELECT COUNT(DISTINCT promotionID) FROM PROMOTION_DIM WHERE promotionID != 'NO_PROMO')
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual;
-- Additionally, check that each SCD2 dimension has exactly one current row per key (already covered in Section 9)

-- ============================================================
-- 7. FACT RECONCILIATION
--    Source views should match fact tables (after incremental).
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 7. FACT RECONCILIATION
PROMPT ============================================================

SELECT
    'SALES_FACT' check_name,
    (SELECT COUNT(*) FROM VW_SALES) source_rows,
    (SELECT COUNT(*) FROM SALES_FACT) target_rows,
    CASE
        WHEN (SELECT COUNT(*) FROM VW_SALES) = (SELECT COUNT(*) FROM SALES_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END result
FROM dual

UNION ALL

SELECT
    'PURCHASE_FACT',
    (SELECT COUNT(*) FROM VW_PURCHASE),
    (SELECT COUNT(*) FROM PURCHASE_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_PURCHASE) = (SELECT COUNT(*) FROM PURCHASE_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'PRODUCT_RATING_FACT',
    (SELECT COUNT(*) FROM VW_RATING),
    (SELECT COUNT(*) FROM PRODUCT_RATING_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_RATING) = (SELECT COUNT(*) FROM PRODUCT_RATING_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'RETURN_FACT',
    (SELECT COUNT(*) FROM VW_RETURN),
    (SELECT COUNT(*) FROM RETURN_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_RETURN) = (SELECT COUNT(*) FROM RETURN_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual;

-- ============================================================
-- 8. DATE_DIM VALIDATION 
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 8. DATE_DIM VALIDATION
PROMPT ============================================================

SELECT
    MIN(cal_date) AS first_date,
    MAX(cal_date) AS last_date,
    COUNT(*) AS date_rows,
    CASE
        WHEN MIN(cal_date) = DATE '2020-01-01'
         AND MAX(cal_date) = DATE '2026-12-31'
         AND COUNT(*) = 2557
        THEN 'PASS'
        ELSE 'FAIL'
    END AS result
FROM DATE_DIM;


-- ============================================================
-- 9. TYPE 2 DIMENSION VALIDATION
--    Ensure each business key has exactly one current row.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 9. TYPE 2 DIMENSION VALIDATION
PROMPT ============================================================

SELECT
    'CUSTOMER CURRENT DUPLICATES' check_name,
    COUNT(*) issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM (
    SELECT customerID
    FROM CUSTOMER_DIM
    WHERE is_current_flag = 'Y'
    GROUP BY customerID
    HAVING COUNT(*) > 1
)

UNION ALL

SELECT
    'STAFF CURRENT DUPLICATES',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT staffID
    FROM STAFF_DIM
    WHERE is_current_flag = 'Y'
    GROUP BY staffID
    HAVING COUNT(*) > 1
)

UNION ALL

SELECT
    'PRODUCT CURRENT DUPLICATES',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT productID
    FROM PRODUCT_DIM
    WHERE is_current_flag = 'Y'
    GROUP BY productID
    HAVING COUNT(*) > 1
);


-- ============================================================
-- 10. VERIFY EXPECTED SCD CHANGES FROM MANIFEST
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 10. SCD2 CHANGE VERIFICATION (per manifest)
PROMPT ============================================================

PROMPT --- CUSTOMER_DIM tier changes ---

-- Expected: C00715: NON_MEMBER -> SILVER (change date 2026-01-05)
-- C00221: SILVER -> GOLD (change date 2026-01-05)
-- C00524: GOLD -> PLATINUM (change date 2026-01-05)
COLUMN "CUSTOMER_ID" FORMAT A12
COLUMN "MEMBERSHIP_TIER" FORMAT A18
COLUMN "EFFECTIVE_START" FORMAT A18
COLUMN "EFFECTIVE_END" FORMAT A18
COLUMN "CURRENT" FORMAT A7
SELECT
    customerID AS "CUSTOMER_ID",
    membershipTier AS "MEMBERSHIP_TIER",
    TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
    TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
    is_current_flag AS "CURRENT"
FROM CUSTOMER_DIM
WHERE customerID IN ('C00715','C00221','C00524')
ORDER BY customerID, effective_start_date;

PROMPT --- STAFF_DIM role/branch changes ---

-- Expected: S003: CASHIER -> MANAGER (same branch B001) change 2026-01-01
-- S025: CASHIER (B003) -> CASHIER (B006) change 2026-01-01
-- S019: STOCK_STAFF (B002) -> ADMIN (B002) change 2026-01-01

SELECT
    staffID AS "STAFF_ID",
    role AS "ROLE",
    branchID AS "BRANCH_ID",
    TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
    TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
    is_current_flag AS "CURRENT"
FROM STAFF_DIM
WHERE staffID IN ('S003','S025','S019')
ORDER BY staffID, effective_start_date;

PROMPT --- PRODUCT_DIM price/cost changes ---

-- Expected new versions for P002, P007, P014, P020, P025, P033, P047, P048
-- EffectiveFrom dates: 2026-01-10 for first six, 2026-01-15 for last two.

SELECT
    productID AS "PRODUCT_ID",
    standardSellingPrice AS "SELLING_PRICE",
    standardUnitCost AS "UNIT_COST",
    TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
    TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
    is_current_flag AS "CURRENT"
FROM PRODUCT_DIM
WHERE productID IN ('P002','P007','P014','P020','P025','P033','P047','P048')
--  AND effective_start_date >= DATE '2026-01-01'
ORDER BY productID, effective_start_date;


-- ============================================================
-- 11. DATA CLEANING VALIDATION
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 11. DATA CLEANING VALIDATION
PROMPT ============================================================


-- ------------------------------------------------------------
-- CUSTOMER cleaning (C02502)
-- Name: TRIM + INITCAP
-- DOB: NULL if future date
-- ------------------------------------------------------------

PROMPT
PROMPT === CUSTOMER cleaning (C02502) ===

COLUMN "CUSTOMER_ID"      FORMAT A12
COLUMN "CUSTOMER_NAME"    FORMAT A25
COLUMN "DATE_OF_BIRTH"    FORMAT A15
COLUMN "REGISTERED_DATE"  FORMAT A15
COLUMN "MEMBERSHIP_TIER"  FORMAT A18

SELECT
    customerID AS "CUSTOMER_ID",
    customerName AS "CUSTOMER_NAME",
    TO_CHAR(dateOfBirth, 'DD-MON-YYYY') AS "DATE_OF_BIRTH",
    TO_CHAR(registeredDate, 'DD-MON-YYYY') AS "REGISTERED_DATE",
    membershipTier AS "MEMBERSHIP_TIER"
FROM CUSTOMER_DIM
WHERE customerID = 'C02502'
  AND is_current_flag = 'Y';


-- ------------------------------------------------------------
-- BRANCH cleaning (B002)
-- City/State: TRIM + normalize internal whitespace + INITCAP
-- ------------------------------------------------------------

PROMPT
PROMPT === BRANCH cleaning (B002) ===

COLUMN "BRANCH_ID"    FORMAT A12
COLUMN "BRANCH_NAME"  FORMAT A25
COLUMN "CITY"         FORMAT A20
COLUMN "STATE"        FORMAT A15

SELECT
    branchID AS "BRANCH_ID",
    branchName AS "BRANCH_NAME",
    city AS "CITY",
    state AS "STATE"
FROM BRANCH_DIM
WHERE branchID = 'B002';


-- ------------------------------------------------------------
-- SUPPLIER cleaning (SUP03)
-- Email: NULL if invalid
-- City/State: TRIM + normalize internal whitespace + INITCAP
-- ------------------------------------------------------------

PROMPT
PROMPT === SUPPLIER cleaning (SUP03) ===

COLUMN "SUPPLIER_ID"     FORMAT A15
COLUMN "SUPPLIER_NAME"   FORMAT A30
COLUMN "SUPPLIER_EMAIL"  FORMAT A25
COLUMN "CITY"            FORMAT A20
COLUMN "STATE"           FORMAT A15

SELECT
    supplierID AS "SUPPLIER_ID",
    supplierName AS "SUPPLIER_NAME",
    supplierEmail AS "SUPPLIER_EMAIL",
    city AS "CITY",
    state AS "STATE"
FROM SUPPLIER_DIM
WHERE supplierID = 'SUP03';


-- ------------------------------------------------------------
-- STAFF phone cleaning (S025)
-- Phone: formatted as +601X-XXXXXXX
-- ------------------------------------------------------------

PROMPT
PROMPT === STAFF phone cleaning (S025) ===

COLUMN "STAFF_ID"        FORMAT A12
COLUMN "STAFF_NAME"      FORMAT A25
COLUMN "STAFF_PHONE"     FORMAT A18

SELECT
    staffID AS "STAFF_ID",
    staffName AS "STAFF_NAME",
    staffPhoneNum AS "STAFF_PHONE"
FROM STAFF_DIM
WHERE staffID = 'S025'
  AND is_current_flag = 'Y';


-- ------------------------------------------------------------
-- PRODUCT name cleaning (P032)
-- Name: TRIM + INITCAP
-- ------------------------------------------------------------

PROMPT
PROMPT === PRODUCT name cleaning (P032) ===

COLUMN "PRODUCT_ID"    FORMAT A12
COLUMN "PRODUCT_NAME"  FORMAT A30

SELECT
    productID AS "PRODUCT_ID",
    productName AS "PRODUCT_NAME"
FROM PRODUCT_DIM
WHERE productID = 'P032'
  AND is_current_flag = 'Y';



-- ============================================================
-- 12. BASIC FACT QUALITY CHECKS
-- (same as in initial validation)
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 12. BASIC FACT QUALITY CHECKS
PROMPT ============================================================

SELECT
    'SALES NEGATIVE NET AMOUNT' check_name,
    COUNT(*) issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM SALES_FACT
WHERE netSalesAmount < 0

UNION ALL

SELECT
    'SALES NONPOSITIVE QUANTITY',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM SALES_FACT
WHERE quantitySold <= 0

UNION ALL

SELECT
    'PURCHASE RECEIVED > ORDERED',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PURCHASE_FACT
WHERE quantityReceived > quantityOrdered

UNION ALL

SELECT
    'RATING OUTSIDE 1-5',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PRODUCT_RATING_FACT
WHERE ratingScore NOT BETWEEN 1 AND 5

UNION ALL

SELECT
    'RETURN NONPOSITIVE QUANTITY',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM RETURN_FACT
WHERE quantityReturned <= 0

UNION ALL

SELECT
    'RETURN NEGATIVE REFUND',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM RETURN_FACT
WHERE refundAmount < 0;


-- ============================================================
-- 13. INVENTORY FACT VALIDATION
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 13. INVENTORY FACT VALIDATION
PROMPT ============================================================

SELECT
    COUNT(*) AS invalid_balance_rows,
    CASE
        WHEN COUNT(*) = 0 THEN 'PASS'
        ELSE 'FAIL'
    END AS result
FROM INVENTORY_FACT
WHERE closingQuantity <>
      openingQuantity
      + receivedQuantity
      + returnInQuantity
      - soldQuantity;

SELECT
    COUNT(*) AS negative_closing_rows,
    CASE
        WHEN COUNT(*) = 0 THEN 'PASS'
        ELSE 'FAIL'
    END AS result
FROM INVENTORY_FACT
WHERE closingQuantity < 0;


-- ============================================================
-- 14. SAMPLE OLAP OUTPUT (recently added data)
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 14. SAMPLE OLAP OUTPUT (latest records)
PROMPT ============================================================

-- Set formatting for SALES_FACT sample
CLEAR COLUMNS
COLUMN orderID FORMAT A12 HEADING 'Order ID'
COLUMN orderItemID FORMAT A16 HEADING 'Order Item'
COLUMN date_key FORMAT 999999 HEADING 'Date Key'
COLUMN customer_key FORMAT 999999 HEADING 'Cust Key'
COLUMN product_key FORMAT 999999 HEADING 'Prod Key'
COLUMN branch_key FORMAT 999999 HEADING 'Branch'
COLUMN quantitySold FORMAT 9,990 HEADING 'Qty'
COLUMN netSalesAmount FORMAT 9,990.99 HEADING 'Net Sales'
COLUMN grossProfitAmount FORMAT 9,990.99 HEADING 'Profit'

PROMPT
PROMPT SAMPLE SALES_FACT (new orders from subsequent batch)
PROMPT

SELECT *
FROM (
SELECT
    orderID,
    orderItemID,
    date_key,
    customer_key,
    product_key,
    branch_key,
    quantitySold,
    netSalesAmount,
    grossProfitAmount
FROM SALES_FACT
    ORDER BY date_key DESC, orderID
)
WHERE ROWNUM <= 10;

PROMPT
PROMPT ============================================================
PROMPT SAMPLE CUSTOMER_DIM (showing current rows only)
PROMPT ============================================================

COLUMN "CUSTOMER_KEY"       FORMAT 999999
COLUMN "CUSTOMER_ID"        FORMAT A12
COLUMN "CUSTOMER_NAME"      FORMAT A25
COLUMN "MEMBERSHIP_TIER"    FORMAT A18
COLUMN "EFFECTIVE_START"    FORMAT A18
COLUMN "EFFECTIVE_END"      FORMAT A18
COLUMN "IS_CURRENT"         FORMAT A10

SELECT *
FROM (
    SELECT
        customer_key AS "CUSTOMER_KEY",
        customerID AS "CUSTOMER_ID",
        customerName AS "CUSTOMER_NAME",
        membershipTier AS "MEMBERSHIP_TIER",
        TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
        TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
        is_current_flag AS "IS_CURRENT"
    FROM CUSTOMER_DIM
    WHERE is_current_flag = 'Y'
    ORDER BY customer_key DESC
)
WHERE ROWNUM <= 5;


PROMPT
PROMPT ============================================================
PROMPT INCREMENTAL ETL SCRIPT FINISHED
PROMPT ============================================================