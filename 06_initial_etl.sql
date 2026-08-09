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
PROMPT INITIAL ETL EXECUTION
PROMPT ============================================================


-- ============================================================
-- 1. PRE-CHECK: PROCEDURE STATUS
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 1. PROCEDURE STATUS BEFORE INITIAL ETL
PROMPT ============================================================

COLUMN object_name FORMAT A28
COLUMN status FORMAT A10

SELECT
    object_name,
    status
FROM user_objects
WHERE object_type = 'PROCEDURE'
  AND object_name IN (
        'PR_LOAD_DATE',
        'PR_LOAD_CUSTOMER',
        'PR_LOAD_BRANCH',
        'PR_LOAD_STAFF',
        'PR_LOAD_PRODUCT',
        'PR_LOAD_PROMOTION',
        'PR_LOAD_SUPPLIER',
        'PR_LOAD_SALES',
        'PR_LOAD_PURCHASE',
        'PR_LOAD_INVENTORY',
        'PR_LOAD_RATING',
        'PR_LOAD_RETURN',
        'PR_INITIAL_ETL'
  )
ORDER BY object_name;


-- ============================================================
-- 2. PRE-CHECK: OLAP ROW COUNTS
-- Expected to be zero on a clean first run.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 2. OLAP ROW COUNTS BEFORE INITIAL ETL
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
-- 3. SOURCE VIEW ROW COUNTS
-- These are the rows available for the initial ETL.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 3. SOURCE VIEW ROW COUNTS
PROMPT ============================================================

COLUMN view_name FORMAT A24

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
-- 4. EXECUTE THE MASTER INITIAL ETL PROCEDURE
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 4. EXECUTING PR_INITIAL_ETL
PROMPT ============================================================

EXEC PR_INITIAL_ETL;


-- ============================================================
-- 5. OLAP ROW COUNTS AFTER INITIAL ETL
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 5. OLAP ROW COUNTS AFTER INITIAL ETL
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
--
-- STAFF_DIM has one additional UNKNOWN / NOT_APPLICABLE row.
-- PROMOTION_DIM has one additional NO_PROMO row.
-- PRODUCT_DIM count should match VW_PRODUCT because each historical
-- price/cost version is loaded as one Type 2 product-dimension row.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 6. DIMENSION RECONCILIATION
PROMPT ============================================================

COLUMN check_name FORMAT A34
COLUMN source_rows FORMAT 999999999
COLUMN target_rows FORMAT 999999999
COLUMN result FORMAT A8

SELECT
    'CUSTOMER_DIM' check_name,
    (SELECT COUNT(*) FROM VW_CUSTOMER) source_rows,
    (SELECT COUNT(*) FROM CUSTOMER_DIM) target_rows,
    CASE
        WHEN (SELECT COUNT(*) FROM VW_CUSTOMER)
           = (SELECT COUNT(*) FROM CUSTOMER_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END result
FROM dual

UNION ALL

SELECT
    'BRANCH_DIM',
    (SELECT COUNT(*) FROM VW_BRANCH),
    (SELECT COUNT(*) FROM BRANCH_DIM),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_BRANCH)
           = (SELECT COUNT(*) FROM BRANCH_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'STAFF_DIM (+ UNKNOWN)',
    (SELECT COUNT(*) FROM VW_STAFF) + 1,
    (SELECT COUNT(*) FROM STAFF_DIM),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_STAFF) + 1
           = (SELECT COUNT(*) FROM STAFF_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'PRODUCT_DIM',
    (SELECT COUNT(*) FROM VW_PRODUCT),
    (SELECT COUNT(*) FROM PRODUCT_DIM),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_PRODUCT)
           = (SELECT COUNT(*) FROM PRODUCT_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'PROMOTION_DIM (+ NO_PROMO)',
    (SELECT COUNT(*) FROM VW_PROMOTION) + 1,
    (SELECT COUNT(*) FROM PROMOTION_DIM),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_PROMOTION) + 1
           = (SELECT COUNT(*) FROM PROMOTION_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'SUPPLIER_DIM',
    (SELECT COUNT(*) FROM VW_SUPPLIER),
    (SELECT COUNT(*) FROM SUPPLIER_DIM),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_SUPPLIER)
           = (SELECT COUNT(*) FROM SUPPLIER_DIM)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual;


-- ============================================================
-- 7. FACT RECONCILIATION
--
-- SALES, PURCHASE, RATING and RETURN source-view grains are designed
-- to correspond directly to the target fact grains.
--
-- INVENTORY is not compared by row count because the ETL expands
-- movement data into daily Product x Branch x Date snapshots.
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
        WHEN (SELECT COUNT(*) FROM VW_SALES)
           = (SELECT COUNT(*) FROM SALES_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END result
FROM dual

UNION ALL

SELECT
    'PURCHASE_FACT',
    (SELECT COUNT(*) FROM VW_PURCHASE),
    (SELECT COUNT(*) FROM PURCHASE_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_PURCHASE)
           = (SELECT COUNT(*) FROM PURCHASE_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'PRODUCT_RATING_FACT',
    (SELECT COUNT(*) FROM VW_RATING),
    (SELECT COUNT(*) FROM PRODUCT_RATING_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_RATING)
           = (SELECT COUNT(*) FROM PRODUCT_RATING_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual

UNION ALL

SELECT
    'RETURN_FACT',
    (SELECT COUNT(*) FROM VW_RETURN),
    (SELECT COUNT(*) FROM RETURN_FACT),
    CASE
        WHEN (SELECT COUNT(*) FROM VW_RETURN)
           = (SELECT COUNT(*) FROM RETURN_FACT)
        THEN 'PASS' ELSE 'FAIL'
    END
FROM dual;


-- ============================================================
-- 8. DATE_DIM VALIDATION
-- 2020-01-01 to 2026-12-31 inclusive = 2,557 dates.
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
--
-- During the initial load:
-- - CUSTOMER_DIM should have one current row per CustomerID.
-- - STAFF_DIM should have one current row per StaffID.
-- - PRODUCT_DIM may have multiple historical rows per ProductID,
--   but exactly one current row per ProductID.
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


PROMPT
PROMPT PRODUCT_DIM VERSION SUMMARY
PROMPT

COLUMN productID FORMAT A12

SELECT
    productID,
    COUNT(*) AS version_count,
    SUM(CASE WHEN is_current_flag = 'Y' THEN 1 ELSE 0 END)
        AS current_version_count
FROM PRODUCT_DIM
GROUP BY productID
ORDER BY productID;


-- ============================================================
-- 10. SPECIAL DIMENSION MEMBERS
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 10. SPECIAL DIMENSION MEMBERS
PROMPT ============================================================

SELECT
    staff_key,
    staffID,
    staffName,
    role,
    branchID
FROM STAFF_DIM
WHERE staff_key = 0;

SELECT
    promotion_key,
    promotionID,
    promotionName
FROM PROMOTION_DIM
WHERE promotion_key = 0;


-- ============================================================
-- 11. INVENTORY FACT VALIDATION
--
-- Required accounting identity:
-- Closing =
-- Opening + Received + Return In - Sold
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 11. INVENTORY FACT VALIDATION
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
-- 12. BASIC FACT QUALITY CHECKS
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
-- 13. SAMPLE OLAP OUTPUT
-- Small samples prove that records now exist in the warehouse.
-- ============================================================

PROMPT
PROMPT ============================================================
PROMPT 13. SAMPLE OLAP OUTPUT
PROMPT ============================================================

PROMPT
PROMPT SAMPLE CUSTOMER_DIM ROWS
PROMPT

SELECT *
FROM (
    SELECT
        customer_key,
        customerID,
        customerName,
        membershipTier,
        effective_start_date,
        effective_end_date,
        is_current_flag
    FROM CUSTOMER_DIM
    ORDER BY customer_key
)
WHERE ROWNUM <= 5;


PROMPT
PROMPT SAMPLE PRODUCT_DIM ROWS
PROMPT

SELECT *
FROM (
    SELECT
        product_key,
        productID,
        productName,
        standardSellingPrice,
        standardUnitCost,
        effective_start_date,
        effective_end_date,
        is_current_flag
    FROM PRODUCT_DIM
    ORDER BY productID, effective_start_date
)
WHERE ROWNUM <= 10;


PROMPT
PROMPT SAMPLE SALES_FACT ROWS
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
    ORDER BY orderID, orderItemID
)
WHERE ROWNUM <= 10;


PROMPT
PROMPT ============================================================
PROMPT INITIAL ETL SCRIPT FINISHED
PROMPT ============================================================
