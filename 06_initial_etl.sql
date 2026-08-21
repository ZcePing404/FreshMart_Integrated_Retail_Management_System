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
PROMPT INITIAL ETL EXECUTION
PROMPT ============================================================



-- PRE-CHECK: PROCEDURE STATUS


PROMPT
PROMPT PROCEDURE STATUS BEFORE INITIAL ETL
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



-- PRE-CHECK: OLAP ROW COUNTS


PROMPT
PROMPT OLAP ROW COUNTS BEFORE INITIAL ETL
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



-- SOURCE VIEW ROW COUNTS

PROMPT
PROMPT SOURCE VIEW ROW COUNTS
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



-- EXECUTE THE MASTER INITIAL ETL PROCEDURE


PROMPT
PROMPT EXECUTING PR_INITIAL_ETL
PROMPT ============================================================

EXEC PR_INITIAL_ETL;



-- OLAP ROW COUNTS AFTER INITIAL ETL


PROMPT
PROMPT OLAP ROW COUNTS AFTER INITIAL ETL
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



-- DIMENSION RECONCILIATION

PROMPT
PROMPT DIMENSION RECONCILIATION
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



-- FACT RECONCILIATION


PROMPT
PROMPT FACT RECONCILIATION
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



-- DATE_DIM VALIDATION


PROMPT
PROMPT DATE_DIM VALIDATION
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



-- TYPE 2 DIMENSION VALIDATION


PROMPT
PROMPT TYPE 2 DIMENSION VALIDATION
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



-- DIMENSION CLEANSING / STANDARDIZATION VALIDATION


PROMPT
PROMPT DIMENSION CLEANSING / STANDARDIZATION VALIDATION
PROMPT ============================================================

SELECT
    'CUSTOMER TEXT STANDARDIZATION' check_name,
    COUNT(*) issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM CUSTOMER_DIM
WHERE customerName <> TRIM(customerName)
   OR REGEXP_LIKE(customerName, '[[:space:]]{2,}')
   OR gender <> UPPER(TRIM(gender))
   OR membershipTier <> UPPER(TRIM(membershipTier))

UNION ALL

SELECT
    'BRANCH TEXT STANDARDIZATION',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM BRANCH_DIM
WHERE branchName <> TRIM(branchName)
   OR city <> TRIM(city)
   OR state <> TRIM(state)
   OR REGEXP_LIKE(branchName, '[[:space:]]{2,}')
   OR REGEXP_LIKE(city, '[[:space:]]{2,}')
   OR REGEXP_LIKE(state, '[[:space:]]{2,}')

UNION ALL

SELECT
    'STAFF TEXT STANDARDIZATION',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM STAFF_DIM
WHERE staffID <> 'UNKNOWN'
  AND (staffName <> TRIM(staffName)
       OR staffEmail <> LOWER(TRIM(staffEmail))
       OR staffPhoneNum <> TRIM(staffPhoneNum)
       OR role <> UPPER(TRIM(role))
       OR REGEXP_LIKE(staffName, '[[:space:]]{2,}'))

UNION ALL

SELECT
    'PRODUCT TEXT STANDARDIZATION',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PRODUCT_DIM
WHERE productName <> TRIM(productName)
   OR categoryName <> TRIM(categoryName)
   OR unitMeasure <> UPPER(TRIM(unitMeasure))
   OR REGEXP_LIKE(productName, '[[:space:]]{2,}')
   OR REGEXP_LIKE(categoryName, '[[:space:]]{2,}')

UNION ALL

SELECT
    'PROMOTION TEXT STANDARDIZATION',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PROMOTION_DIM
WHERE promotionName <> TRIM(promotionName)
   OR promotionType <> UPPER(TRIM(promotionType))
   OR campaignChannel <> UPPER(TRIM(campaignChannel))
   OR REGEXP_LIKE(promotionName, '[[:space:]]{2,}')

UNION ALL

SELECT
    'SUPPLIER TEXT STANDARDIZATION',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM SUPPLIER_DIM
WHERE supplierName <> TRIM(supplierName)
   OR supplierEmail <> LOWER(TRIM(supplierEmail))
   OR supplierPhoneNum <> TRIM(supplierPhoneNum)
   OR city <> TRIM(city)
   OR state <> TRIM(state)
   OR REGEXP_LIKE(supplierName, '[[:space:]]{2,}')
   OR REGEXP_LIKE(city, '[[:space:]]{2,}')
   OR REGEXP_LIKE(state, '[[:space:]]{2,}');



-- STAFF BUSINESS-RULE VALIDATION


PROMPT
PROMPT STAFF BUSINESS-RULE VALIDATION
PROMPT ============================================================

PROMPT
PROMPT ACTIVE MANAGER / ADMIN DUPLICATES AT HISTORICAL CUTOFF: EXPECT 0 ROWS
PROMPT

WITH cutoff AS (
    SELECT MAX(OrderDate) AS cutoff_date
    FROM VW_SALES
)
SELECT
    sd.branchID,
    SUM(CASE WHEN sd.role = 'MANAGER' THEN 1 ELSE 0 END) AS manager_count,
    SUM(CASE WHEN sd.role = 'ADMIN' THEN 1 ELSE 0 END) AS admin_count
FROM STAFF_DIM sd
CROSS JOIN cutoff c
WHERE sd.staffID <> 'UNKNOWN'
  AND sd.hireDate <= c.cutoff_date
  AND (sd.resignedDate IS NULL OR sd.resignedDate >= c.cutoff_date)
GROUP BY sd.branchID
HAVING SUM(CASE WHEN sd.role = 'MANAGER' THEN 1 ELSE 0 END) > 1
    OR SUM(CASE WHEN sd.role = 'ADMIN' THEN 1 ELSE 0 END) > 1
ORDER BY sd.branchID;


PROMPT
PROMPT STAFF EMPLOYMENT DATE VALIDATION: EXPECT 0
PROMPT

SELECT
    COUNT(*) AS invalid_staff_dates,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM STAFF_DIM
WHERE staffID <> 'UNKNOWN'
  AND resignedDate IS NOT NULL
  AND resignedDate < hireDate;


PROMPT
PROMPT SALES ASSIGNED OUTSIDE STAFF EMPLOYMENT: EXPECT 0
PROMPT

SELECT
    COUNT(*) AS invalid_staff_sales,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM SALES_FACT sf
JOIN DATE_DIM dd ON sf.date_key = dd.date_key
JOIN STAFF_DIM sd ON sf.staff_key = sd.staff_key
WHERE sd.staffID <> 'UNKNOWN'
  AND (dd.cal_date < sd.hireDate
       OR (sd.resignedDate IS NOT NULL AND dd.cal_date > sd.resignedDate));


PROMPT
PROMPT PURCHASES ASSIGNED OUTSIDE STAFF EMPLOYMENT: EXPECT 0
PROMPT

SELECT
    COUNT(*) AS invalid_staff_purchases,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM PURCHASE_FACT pf
JOIN DATE_DIM dd ON pf.order_date_key = dd.date_key
JOIN STAFF_DIM sd ON pf.staff_key = sd.staff_key
WHERE sd.staffID <> 'UNKNOWN'
  AND (dd.cal_date < sd.hireDate
       OR (sd.resignedDate IS NOT NULL AND dd.cal_date > sd.resignedDate));



-- SPECIAL DIMENSION MEMBERS


PROMPT
PROMPT SPECIAL DIMENSION MEMBERS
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



-- INVENTORY FACT VALIDATION

PROMPT
PROMPT INVENTORY FACT VALIDATION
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



-- BASIC FACT QUALITY CHECKS


PROMPT
PROMPT BASIC FACT QUALITY CHECKS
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



-- SAMPLE OLAP OUTPUT

PROMPT
PROMPT SAMPLE OLAP OUTPUT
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
PROMPT INITIAL ETL SCRIPT FINISHED
PROMPT ============================================================
