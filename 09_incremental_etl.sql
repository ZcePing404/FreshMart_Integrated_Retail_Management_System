SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
SET VERIFY OFF
SET PAGESIZE 200
SET LINESIZE 220
SET TAB OFF
SET TIMING ON
WHENEVER SQLERROR CONTINUE NONE

PROMPT
PROMPT INCREMENTAL ETL EXECUTION
PROMPT ============================================================


-- ================================================================
-- PRE-CHECK: PROCEDURE / FUNCTION STATUS
-- ================================================================

PROMPT
PROMPT PROCEDURE / FUNCTION STATUS BEFORE INCREMENTAL ETL
PROMPT ============================================================

COLUMN object_name FORMAT A28
COLUMN object_type FORMAT A12
COLUMN status FORMAT A10

SELECT object_name, object_type, status
FROM user_objects
WHERE (object_type = 'PROCEDURE' AND object_name IN (
          'PR_INCREMENTAL_CUSTOMER',
          'PR_INCREMENTAL_STAFF',
          'PR_INCREMENTAL_PRODUCT',
          'PR_INCREMENTAL_BRANCH',
          'PR_INCREMENTAL_SUPPLIER',
          'PR_INCREMENTAL_ETL'
      ))
   OR (object_type = 'FUNCTION' AND object_name = 'CLEAN_PHONE')
ORDER BY object_type, object_name;


-- ================================================================
-- PRE-CHECK: OLAP ROW COUNTS
-- ================================================================

PROMPT
PROMPT OLAP ROW COUNTS BEFORE INCREMENTAL ETL
PROMPT ============================================================

COLUMN table_name FORMAT A28
COLUMN row_count FORMAT 999999999

SELECT 'DATE_DIM' table_name, COUNT(*) row_count FROM DATE_DIM
UNION ALL SELECT 'CUSTOMER_DIM', COUNT(*) FROM CUSTOMER_DIM
UNION ALL SELECT 'BRANCH_DIM', COUNT(*) FROM BRANCH_DIM
UNION ALL SELECT 'STAFF_DIM', COUNT(*) FROM STAFF_DIM
UNION ALL SELECT 'PRODUCT_DIM', COUNT(*) FROM PRODUCT_DIM
UNION ALL SELECT 'PROMOTION_DIM', COUNT(*) FROM PROMOTION_DIM
UNION ALL SELECT 'SUPPLIER_DIM', COUNT(*) FROM SUPPLIER_DIM
UNION ALL SELECT 'SALES_FACT', COUNT(*) FROM SALES_FACT
UNION ALL SELECT 'PURCHASE_FACT', COUNT(*) FROM PURCHASE_FACT
UNION ALL SELECT 'INVENTORY_FACT', COUNT(*) FROM INVENTORY_FACT
UNION ALL SELECT 'PRODUCT_RATING_FACT', COUNT(*) FROM PRODUCT_RATING_FACT
UNION ALL SELECT 'RETURN_FACT', COUNT(*) FROM RETURN_FACT;


PROMPT
PROMPT SOURCE VIEW ROW COUNTS (TOTAL AFTER INITIAL + SUBSEQUENT)
PROMPT ============================================================

COLUMN view_name FORMAT A24
COLUMN row_count FORMAT 999999999

SELECT 'VW_CUSTOMER' view_name, COUNT(*) row_count FROM VW_CUSTOMER
UNION ALL SELECT 'VW_BRANCH', COUNT(*) FROM VW_BRANCH
UNION ALL SELECT 'VW_STAFF', COUNT(*) FROM VW_STAFF
UNION ALL SELECT 'VW_PRODUCT', COUNT(*) FROM VW_PRODUCT
UNION ALL SELECT 'VW_PROMOTION', COUNT(*) FROM VW_PROMOTION
UNION ALL SELECT 'VW_SUPPLIER', COUNT(*) FROM VW_SUPPLIER
UNION ALL SELECT 'VW_SALES', COUNT(*) FROM VW_SALES
UNION ALL SELECT 'VW_PURCHASE', COUNT(*) FROM VW_PURCHASE
UNION ALL SELECT 'VW_INVENTORY', COUNT(*) FROM VW_INVENTORY
UNION ALL SELECT 'VW_RATING', COUNT(*) FROM VW_RATING
UNION ALL SELECT 'VW_RETURN', COUNT(*) FROM VW_RETURN;


-- ================================================================
-- EXECUTE MASTER INCREMENTAL ETL
-- ================================================================

PROMPT
PROMPT EXECUTING PR_INCREMENTAL_ETL
PROMPT ============================================================

EXEC PR_INCREMENTAL_ETL;


-- ================================================================
-- POST-LOAD ROW COUNTS
-- ================================================================

PROMPT
PROMPT OLAP ROW COUNTS AFTER INCREMENTAL ETL
PROMPT ============================================================

SELECT 'DATE_DIM' table_name, COUNT(*) row_count FROM DATE_DIM
UNION ALL SELECT 'CUSTOMER_DIM', COUNT(*) FROM CUSTOMER_DIM
UNION ALL SELECT 'BRANCH_DIM', COUNT(*) FROM BRANCH_DIM
UNION ALL SELECT 'STAFF_DIM', COUNT(*) FROM STAFF_DIM
UNION ALL SELECT 'PRODUCT_DIM', COUNT(*) FROM PRODUCT_DIM
UNION ALL SELECT 'PROMOTION_DIM', COUNT(*) FROM PROMOTION_DIM
UNION ALL SELECT 'SUPPLIER_DIM', COUNT(*) FROM SUPPLIER_DIM
UNION ALL SELECT 'SALES_FACT', COUNT(*) FROM SALES_FACT
UNION ALL SELECT 'PURCHASE_FACT', COUNT(*) FROM PURCHASE_FACT
UNION ALL SELECT 'INVENTORY_FACT', COUNT(*) FROM INVENTORY_FACT
UNION ALL SELECT 'PRODUCT_RATING_FACT', COUNT(*) FROM PRODUCT_RATING_FACT
UNION ALL SELECT 'RETURN_FACT', COUNT(*) FROM RETURN_FACT;


-- ================================================================
-- DIMENSION RECONCILIATION
-- ================================================================

PROMPT
PROMPT DIMENSION RECONCILIATION
PROMPT ============================================================

COLUMN check_name FORMAT A38
COLUMN source_rows FORMAT 999999999
COLUMN target_rows FORMAT 999999999
COLUMN result FORMAT A8

WITH src AS (
    SELECT 'CUSTOMER' dim, COUNT(DISTINCT customerID) cnt FROM VW_CUSTOMER UNION ALL
    SELECT 'BRANCH', COUNT(DISTINCT branchID) FROM VW_BRANCH UNION ALL
    SELECT 'STAFF', COUNT(DISTINCT staffID) FROM VW_STAFF UNION ALL
    SELECT 'PRODUCT', COUNT(DISTINCT productID) FROM VW_PRODUCT UNION ALL
    SELECT 'PROMOTION', COUNT(DISTINCT promotionID) FROM VW_PROMOTION UNION ALL
    SELECT 'SUPPLIER', COUNT(DISTINCT supplierID) FROM VW_SUPPLIER
),
tgt AS (
    SELECT 'CUSTOMER' dim, COUNT(DISTINCT customerID) cnt FROM CUSTOMER_DIM UNION ALL
    SELECT 'BRANCH', COUNT(DISTINCT branchID) FROM BRANCH_DIM UNION ALL
    SELECT 'STAFF', COUNT(DISTINCT staffID) FROM STAFF_DIM WHERE staffID <> 'UNKNOWN' UNION ALL
    SELECT 'PRODUCT', COUNT(DISTINCT productID) FROM PRODUCT_DIM UNION ALL
    SELECT 'PROMOTION', COUNT(DISTINCT promotionID) FROM PROMOTION_DIM WHERE promotionID <> 'NO_PROMO' UNION ALL
    SELECT 'SUPPLIER', COUNT(DISTINCT supplierID) FROM SUPPLIER_DIM
)
SELECT src.dim || ' (distinct keys)' check_name,
       src.cnt source_rows,
       tgt.cnt target_rows,
       CASE WHEN src.cnt = tgt.cnt THEN 'PASS' ELSE 'FAIL' END result
FROM src
JOIN tgt ON src.dim = tgt.dim
ORDER BY src.dim;


-- ================================================================
-- FACT RECONCILIATION
-- ================================================================

PROMPT
PROMPT FACT RECONCILIATION
PROMPT ============================================================

SELECT 'SALES_FACT' check_name,
       (SELECT COUNT(*) FROM VW_SALES) source_rows,
       (SELECT COUNT(*) FROM SALES_FACT) target_rows,
       CASE WHEN (SELECT COUNT(*) FROM VW_SALES) = (SELECT COUNT(*) FROM SALES_FACT)
            THEN 'PASS' ELSE 'FAIL' END result
FROM dual
UNION ALL
SELECT 'PURCHASE_FACT',
       (SELECT COUNT(*) FROM VW_PURCHASE),
       (SELECT COUNT(*) FROM PURCHASE_FACT),
       CASE WHEN (SELECT COUNT(*) FROM VW_PURCHASE) = (SELECT COUNT(*) FROM PURCHASE_FACT)
            THEN 'PASS' ELSE 'FAIL' END
FROM dual
UNION ALL
SELECT 'PRODUCT_RATING_FACT',
       (SELECT COUNT(*) FROM VW_RATING),
       (SELECT COUNT(*) FROM PRODUCT_RATING_FACT),
       CASE WHEN (SELECT COUNT(*) FROM VW_RATING) = (SELECT COUNT(*) FROM PRODUCT_RATING_FACT)
            THEN 'PASS' ELSE 'FAIL' END
FROM dual
UNION ALL
SELECT 'RETURN_FACT',
       (SELECT COUNT(*) FROM VW_RETURN),
       (SELECT COUNT(*) FROM RETURN_FACT),
       CASE WHEN (SELECT COUNT(*) FROM VW_RETURN) = (SELECT COUNT(*) FROM RETURN_FACT)
            THEN 'PASS' ELSE 'FAIL' END
FROM dual;


-- ================================================================
-- DATE_DIM VALIDATION
-- ================================================================

PROMPT
PROMPT DATE_DIM VALIDATION
PROMPT ============================================================

SELECT MIN(cal_date) AS first_date,
       MAX(cal_date) AS last_date,
       COUNT(*) AS date_rows,
       CASE
           WHEN MIN(cal_date) = DATE '2020-01-01'
            AND MAX(cal_date) = DATE '2026-12-31'
            AND COUNT(*) = 2557
           THEN 'PASS' ELSE 'FAIL'
       END AS result
FROM DATE_DIM;


-- ================================================================
-- SCD TYPE 2 VALIDATION
-- ================================================================

PROMPT
PROMPT TYPE 2 DIMENSION VALIDATION
PROMPT ============================================================

COLUMN issue_count FORMAT 999999999

SELECT 'CUSTOMER CURRENT DUPLICATES' check_name,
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
SELECT 'STAFF CURRENT DUPLICATES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT staffID
    FROM STAFF_DIM
    WHERE is_current_flag = 'Y'
    GROUP BY staffID
    HAVING COUNT(*) > 1
)
UNION ALL
SELECT 'PRODUCT CURRENT DUPLICATES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT productID
    FROM PRODUCT_DIM
    WHERE is_current_flag = 'Y'
    GROUP BY productID
    HAVING COUNT(*) > 1
);

PROMPT
PROMPT SCD PERIOD OVERLAP VALIDATION - EXPECT 0 FOR ALL
PROMPT ============================================================

SELECT 'CUSTOMER SCD OVERLAPS' check_name, COUNT(*) issue_count,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM (
    SELECT customerID, effective_start_date,
           LAG(effective_end_date) OVER (
               PARTITION BY customerID ORDER BY effective_start_date
           ) prev_end
    FROM CUSTOMER_DIM
)
WHERE prev_end >= effective_start_date
UNION ALL
SELECT 'STAFF SCD OVERLAPS', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT staffID, effective_start_date,
           LAG(effective_end_date) OVER (
               PARTITION BY staffID ORDER BY effective_start_date
           ) prev_end
    FROM STAFF_DIM
    WHERE staffID <> 'UNKNOWN'
)
WHERE prev_end >= effective_start_date
UNION ALL
SELECT 'PRODUCT SCD OVERLAPS', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT productID, effective_start_date,
           LAG(effective_end_date) OVER (
               PARTITION BY productID ORDER BY effective_start_date
           ) prev_end
    FROM PRODUCT_DIM
)
WHERE prev_end >= effective_start_date;


-- ================================================================
-- VERIFY SCD CHANGES
-- ================================================================

PROMPT
PROMPT SCD2 CHANGE VERIFICATION
PROMPT ============================================================

PROMPT == CUSTOMER_DIM: sample 2026 tier changes ==

COLUMN "CUSTOMER_ID" FORMAT A12
COLUMN "MEMBERSHIP_TIER" FORMAT A18
COLUMN "EFFECTIVE_START" FORMAT A18
COLUMN "EFFECTIVE_END" FORMAT A18
COLUMN "CURRENT" FORMAT A7

WITH sample_customer AS (
    SELECT customerID
    FROM (
        SELECT DISTINCT customerID
        FROM CUSTOMER_DIM
        WHERE effective_start_date = DATE '2026-01-01'
        ORDER BY customerID
    )
    WHERE ROWNUM <= 5
)
SELECT d.customerID AS "CUSTOMER_ID",
       d.membershipTier AS "MEMBERSHIP_TIER",
       TO_CHAR(d.effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
       TO_CHAR(d.effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
       d.is_current_flag AS "CURRENT"
FROM CUSTOMER_DIM d
JOIN sample_customer s ON s.customerID = d.customerID
ORDER BY d.customerID, d.effective_start_date;

PROMPT == STAFF_DIM: known 2026 SCD2 changes ==

COLUMN "STAFF_ID" FORMAT A10
COLUMN "ROLE" FORMAT A14
COLUMN "BRANCH_ID" FORMAT A10

SELECT staffID AS "STAFF_ID",
       role AS "ROLE",
       branchID AS "BRANCH_ID",
       monthlySalary AS "SALARY",
       TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
       TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
       is_current_flag AS "CURRENT"
FROM STAFF_DIM
WHERE staffID IN ('S003','S025','S019','S056','S063','S065')
ORDER BY staffID, effective_start_date;

PROMPT == PRODUCT_DIM: sample 2026 price/cost versions ==

COLUMN "PRODUCT_ID" FORMAT A12

SELECT productID AS "PRODUCT_ID",
       standardSellingPrice AS "SELLING_PRICE",
       standardUnitCost AS "UNIT_COST",
       TO_CHAR(effective_start_date, 'DD-MON-YYYY') AS "EFFECTIVE_START",
       TO_CHAR(effective_end_date, 'DD-MON-YYYY') AS "EFFECTIVE_END",
       is_current_flag AS "CURRENT"
FROM PRODUCT_DIM
WHERE productID IN ('P002','P007','P014','P020','P025','P033')
ORDER BY productID, effective_start_date;


-- ================================================================
-- GENERAL CLEANSING / STANDARDIZATION VALIDATION
-- ================================================================
-- These checks mirror the standards established in the revised
-- initial ETL and confirm that the subsequent ETL maintains them.

PROMPT
PROMPT GENERAL DATA CLEANSING VALIDATION - EXPECT 0 FOR ALL
PROMPT ============================================================

SELECT 'CUSTOMER CLEANING ISSUES' check_name, COUNT(*) issue_count,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM CUSTOMER_DIM
WHERE customerName <> INITCAP(REGEXP_REPLACE(TRIM(customerName), '[[:space:]]+', ' '))
   OR gender <> UPPER(TRIM(gender))
   OR membershipTier <> UPPER(TRIM(membershipTier))
UNION ALL
SELECT 'BRANCH CLEANING ISSUES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM BRANCH_DIM
WHERE branchName <> INITCAP(REGEXP_REPLACE(TRIM(branchName), '[[:space:]]+', ' '))
   OR city <> INITCAP(REGEXP_REPLACE(TRIM(city), '[[:space:]]+', ' '))
   OR state <> INITCAP(REGEXP_REPLACE(TRIM(state), '[[:space:]]+', ' '))
UNION ALL
SELECT 'STAFF CLEANING ISSUES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM STAFF_DIM
WHERE staffID <> 'UNKNOWN'
  AND (staffName <> INITCAP(REGEXP_REPLACE(TRIM(staffName), '[[:space:]]+', ' '))
    OR staffEmail <> LOWER(TRIM(staffEmail))
    OR role <> UPPER(TRIM(role))
    OR staffPhoneNum <> clean_phone(staffPhoneNum))
UNION ALL
SELECT 'PRODUCT CLEANING ISSUES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PRODUCT_DIM
WHERE productName <> INITCAP(REGEXP_REPLACE(TRIM(productName), '[[:space:]]+', ' '))
   OR categoryName <> INITCAP(REGEXP_REPLACE(TRIM(categoryName), '[[:space:]]+', ' '))
   OR unitMeasure <> UPPER(TRIM(unitMeasure))
UNION ALL
SELECT 'PROMOTION CLEANING ISSUES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PROMOTION_DIM
WHERE promotionID <> 'NO_PROMO'
  AND (promotionName <> REGEXP_REPLACE(TRIM(promotionName), '[[:space:]]+', ' ')
    OR promotionType <> UPPER(TRIM(promotionType))
    OR campaignChannel <> UPPER(TRIM(campaignChannel)))
UNION ALL
SELECT 'SUPPLIER CLEANING ISSUES', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM SUPPLIER_DIM
WHERE supplierName <> INITCAP(REGEXP_REPLACE(TRIM(supplierName), '[[:space:]]+', ' '))
   OR supplierEmail <> LOWER(TRIM(supplierEmail))
   OR supplierPhoneNum <> clean_phone(supplierPhoneNum)
   OR city <> INITCAP(REGEXP_REPLACE(TRIM(city), '[[:space:]]+', ' '))
   OR state <> INITCAP(REGEXP_REPLACE(TRIM(state), '[[:space:]]+', ' '));


-- ================================================================
-- SHOW THE DELIBERATELY DIRTY SUBSEQUENT-DATA EXAMPLES AFTER CLEANING
-- ================================================================

PROMPT
PROMPT DIRTY-DATA EXAMPLES AFTER TRANSFORMATION
PROMPT ============================================================

-- Without COLUMN formatting these dimension rows print at their declared VARCHAR2 widths
-- (up to 150 chars), so a single row wraps over three or four physical lines and the
-- before/after comparison this section exists to show becomes unreadable. CLEAR COLUMNS
-- first because COLUMN "ROLE" from the SCD2 section above resolves to the same name as the
-- unquoted `role` selected here.

CLEAR COLUMNS
COLUMN customerID     FORMAT A12 HEADING 'Customer ID'
COLUMN customerName   FORMAT A22 HEADING 'Customer Name'
COLUMN date_of_birth  FORMAT A13 HEADING 'Date Of Birth'
COLUMN membershipTier FORMAT A16 HEADING 'Membership Tier'
COLUMN branchID       FORMAT A10 HEADING 'Branch ID'
COLUMN branchName     FORMAT A20 HEADING 'Branch Name'
COLUMN supplierID     FORMAT A11 HEADING 'Supplier ID'
COLUMN supplierName   FORMAT A26 HEADING 'Supplier Name'
COLUMN supplierEmail  FORMAT A28 HEADING 'Supplier Email'
COLUMN staffID        FORMAT A9  HEADING 'Staff ID'
COLUMN staffName      FORMAT A20 HEADING 'Staff Name'
COLUMN staffPhoneNum  FORMAT A16 HEADING 'Phone'
COLUMN role           FORMAT A14 HEADING 'Role'
COLUMN productID      FORMAT A10 HEADING 'Product ID'
COLUMN productName    FORMAT A20 HEADING 'Product Name'
COLUMN categoryName   FORMAT A18 HEADING 'Category'
COLUMN unitMeasure    FORMAT A13 HEADING 'Unit Measure'
COLUMN city           FORMAT A16 HEADING 'City'
COLUMN state          FORMAT A14 HEADING 'State'

PROMPT == Customer C02502: name cleaned, future DOB replaced ==
SELECT customerID, customerName,
       TO_CHAR(dateOfBirth, 'DD-MON-YYYY') AS date_of_birth,
       membershipTier
FROM CUSTOMER_DIM
WHERE customerID = 'C02502'
  AND is_current_flag = 'Y';

PROMPT == Branch B002: city spacing/case cleaned ==
SELECT branchID, branchName, city, state
FROM BRANCH_DIM
WHERE branchID = 'B002';

PROMPT == Supplier SUP03: malformed email handled, city cleaned ==
SELECT supplierID, supplierName, supplierEmail, city, state
FROM SUPPLIER_DIM
WHERE supplierID = 'SUP03';

PROMPT == Staff S025: phone normalized ==
SELECT staffID, staffName, staffPhoneNum, role, branchID
FROM STAFF_DIM
WHERE staffID = 'S025'
  AND is_current_flag = 'Y';

PROMPT == Product P032: name cleaned ==
SELECT productID, productName, categoryName, unitMeasure
FROM PRODUCT_DIM
WHERE productID = 'P032'
  AND is_current_flag = 'Y';

CLEAR COLUMNS


-- ================================================================
-- STAFF BUSINESS-RULE VALIDATION
-- ================================================================

PROMPT
PROMPT STAFF BUSINESS-RULE VALIDATION
PROMPT ============================================================

-- Re-declared here rather than inherited: the dirty-data block above clears columns.
COLUMN check_name  FORMAT A38
COLUMN issue_count FORMAT 999999999
COLUMN result      FORMAT A8
COLUMN branchID    FORMAT A10 HEADING 'Branch ID'

PROMPT == Active manager/admin count at latest sales date: EXPECT 0 ROWS ==

WITH cutoff AS (
    SELECT MAX(dd.cal_date) cutoff_date
    FROM SALES_FACT sf
    JOIN DATE_DIM dd ON sf.date_key = dd.date_key
), active_staff AS (
    SELECT sd.*
    FROM STAFF_DIM sd
    CROSS JOIN cutoff c
    WHERE sd.is_current_flag = 'Y'
      AND sd.staffID <> 'UNKNOWN'
      AND sd.hireDate <= c.cutoff_date
      AND (sd.resignedDate IS NULL OR sd.resignedDate >= c.cutoff_date)
)
SELECT branchID,
       SUM(CASE WHEN role = 'MANAGER' THEN 1 ELSE 0 END) manager_count,
       SUM(CASE WHEN role = 'ADMIN' THEN 1 ELSE 0 END) admin_count
FROM active_staff
GROUP BY branchID
HAVING SUM(CASE WHEN role = 'MANAGER' THEN 1 ELSE 0 END) <> 1
    OR SUM(CASE WHEN role = 'ADMIN' THEN 1 ELSE 0 END) <> 1;

PROMPT == 2026 downsized branch headcount targets ==

WITH cutoff AS (
    SELECT MAX(dd.cal_date) cutoff_date
    FROM SALES_FACT sf
    JOIN DATE_DIM dd ON sf.date_key = dd.date_key
), counts AS (
    SELECT sd.branchID,
           SUM(CASE WHEN sd.role = 'CASHIER' THEN 1 ELSE 0 END) cashier_count,
           SUM(CASE WHEN sd.role = 'STOCK_STAFF' THEN 1 ELSE 0 END) stock_count
    FROM STAFF_DIM sd
    CROSS JOIN cutoff c
    WHERE sd.is_current_flag = 'Y'
      AND sd.staffID <> 'UNKNOWN'
      AND sd.hireDate <= c.cutoff_date
      AND (sd.resignedDate IS NULL OR sd.resignedDate >= c.cutoff_date)
      AND sd.branchID IN ('B003','B006','B007')
    GROUP BY sd.branchID
)
SELECT branchID, cashier_count, stock_count,
       CASE
           WHEN branchID IN ('B003','B006') AND cashier_count = 1 AND stock_count = 1 THEN 'PASS'
           WHEN branchID = 'B007' AND cashier_count = 1 AND stock_count = 2 THEN 'PASS'
           ELSE 'FAIL'
       END result
FROM counts
ORDER BY branchID;

PROMPT == Invalid staff dates: EXPECT 0 ==
SELECT COUNT(*) invalid_staff_dates,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM STAFF_DIM
WHERE staffID <> 'UNKNOWN'
  AND resignedDate IS NOT NULL
  AND resignedDate < hireDate;

PROMPT == Sales outside staff employment / branch: EXPECT 0 FOR BOTH ==

SELECT 'SALES OUTSIDE EMPLOYMENT' check_name, COUNT(*) issue_count,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM SALES_FACT sf
JOIN DATE_DIM dd ON sf.date_key = dd.date_key
JOIN STAFF_DIM sd ON sf.staff_key = sd.staff_key
WHERE sd.staffID <> 'UNKNOWN'
  AND (dd.cal_date < sd.hireDate
       OR (sd.resignedDate IS NOT NULL AND dd.cal_date > sd.resignedDate))
UNION ALL
SELECT 'SALES STAFF WRONG BRANCH', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM SALES_FACT sf
JOIN STAFF_DIM sd ON sf.staff_key = sd.staff_key
JOIN BRANCH_DIM bd ON sf.branch_key = bd.branch_key
WHERE sd.staffID <> 'UNKNOWN'
  AND sd.branchID <> bd.branchID;

PROMPT == Purchases outside staff employment / branch: EXPECT 0 FOR BOTH ==

SELECT 'PURCHASE OUTSIDE EMPLOYMENT' check_name, COUNT(*) issue_count,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM PURCHASE_FACT pf
JOIN DATE_DIM dd ON pf.order_date_key = dd.date_key
JOIN STAFF_DIM sd ON pf.staff_key = sd.staff_key
WHERE sd.staffID <> 'UNKNOWN'
  AND (dd.cal_date < sd.hireDate
       OR (sd.resignedDate IS NOT NULL AND dd.cal_date > sd.resignedDate))
UNION ALL
SELECT 'PURCHASE STAFF WRONG BRANCH', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PURCHASE_FACT pf
JOIN STAFF_DIM sd ON pf.staff_key = sd.staff_key
JOIN BRANCH_DIM bd ON pf.branch_key = bd.branch_key
WHERE sd.staffID <> 'UNKNOWN'
  AND sd.branchID <> bd.branchID;


-- ================================================================
-- BASIC FACT QUALITY CHECKS
-- ================================================================

PROMPT
PROMPT BASIC FACT QUALITY CHECKS
PROMPT ============================================================

SELECT 'SALES NEGATIVE NET AMOUNT' check_name, COUNT(*) issue_count,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END result
FROM SALES_FACT
WHERE netSalesAmount < 0
UNION ALL
SELECT 'SALES NONPOSITIVE QUANTITY', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM SALES_FACT
WHERE quantitySold <= 0
UNION ALL
SELECT 'PURCHASE RECEIVED > ORDERED', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PURCHASE_FACT
WHERE quantityReceived > quantityOrdered
UNION ALL
SELECT 'RATING OUTSIDE 1-5', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM PRODUCT_RATING_FACT
WHERE ratingScore NOT BETWEEN 1 AND 5
UNION ALL
SELECT 'RETURN NONPOSITIVE QUANTITY', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM RETURN_FACT
WHERE quantityReturned <= 0
UNION ALL
SELECT 'RETURN NEGATIVE REFUND', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM RETURN_FACT
WHERE refundAmount < 0;


-- ================================================================
-- INVENTORY FACT VALIDATION
-- ================================================================

PROMPT
PROMPT INVENTORY FACT VALIDATION
PROMPT ============================================================

SELECT COUNT(*) AS invalid_balance_rows,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM INVENTORY_FACT
WHERE closingQuantity <>
      openingQuantity + receivedQuantity + returnInQuantity - soldQuantity;

SELECT COUNT(*) AS negative_closing_rows,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM INVENTORY_FACT
WHERE closingQuantity < 0;


-- ================================================================
-- SAMPLE RECENT OLAP OUTPUT
-- ================================================================

PROMPT
PROMPT SAMPLE OLAP OUTPUT (LATEST RECORDS)
PROMPT ============================================================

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

SELECT *
FROM (
    SELECT orderID, orderItemID, date_key, customer_key, product_key,
           branch_key, quantitySold, netSalesAmount, grossProfitAmount
    FROM SALES_FACT
    ORDER BY date_key DESC, orderID
)
WHERE ROWNUM <= 10;

PROMPT
PROMPT INCREMENTAL ETL SCRIPT FINISHED
PROMPT ============================================================
