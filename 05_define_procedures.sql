SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
WHENEVER SQLERROR CONTINUE NONE

PROMPT
PROMPT ============================================================
PROMPT FRESHMART INITIAL ETL PROCEDURE DEFINITIONS
PROMPT ============================================================
PROMPT This file DEFINES the procedures only.
PROMPT It does NOT execute the initial ETL.
PROMPT Run 06_initial_etl.sql later to execute PR_INITIAL_ETL.
PROMPT ============================================================


-- ============================================================
-- 1. LOAD DATE_DIM
-- Calendar covers 2020-01-01 through 2026-12-31.
-- Festive/business periods align with the demand patterns in the source data.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_DATE
AS
    v_date      DATE := DATE '2020-01-01';
    v_end_date  DATE := DATE '2026-12-31';
    v_rows      NUMBER := 0;
    v_festive   VARCHAR2(60);
    v_holiday   CHAR(1);
BEGIN
    WHILE v_date <= v_end_date LOOP

        v_festive :=
            CASE
                -- Festive-demand windows represented in the OLTP business data.
                WHEN v_date BETWEEN DATE '2020-05-14' AND DATE '2020-06-01'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2021-05-03' AND DATE '2021-05-21'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2022-04-22' AND DATE '2022-05-10'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2023-04-12' AND DATE '2023-04-30'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2024-03-31' AND DATE '2024-04-18'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2025-03-21' AND DATE '2025-04-08'
                    THEN 'HARI RAYA SEASON'
                WHEN v_date BETWEEN DATE '2026-03-10' AND DATE '2026-03-28'
                    THEN 'HARI RAYA SEASON'

                -- Explicit business-calendar events.
                WHEN TO_CHAR(v_date, 'MM-DD') = '12-25'
                    THEN 'CHRISTMAS'

                -- November and December are treated as the year-end business season.
                WHEN TO_NUMBER(TO_CHAR(v_date, 'MM')) IN (11, 12)
                    THEN 'YEAR END SEASON'

                ELSE NULL
            END;

        v_holiday :=
            CASE
                WHEN TO_CHAR(v_date, 'MM-DD') IN
                     ('01-01','05-01','08-31','09-16','12-25')
                    THEN 'Y'
                ELSE 'N'
            END;

        INSERT INTO DATE_DIM (
            date_key,
            cal_date,
            full_desc,
            day_week,
            day_num_month,
            day_num_year,
            last_day_ind,
            cal_week_end_date,
            cal_week_year,
            month_name,
            cal_month_year,
            cal_year_month,
            cal_quarter,
            cal_year_quarter,
            cal_year,
            holiday_ind,
            weekday_ind,
            festive_event
        )
        SELECT
            DATE_SEQ.NEXTVAL,
            v_date,
            TO_CHAR(v_date, 'FMDay, DD FMMonth YYYY',
                    'NLS_DATE_LANGUAGE=ENGLISH'),
            TO_CHAR(v_date, 'FMDAY',
                    'NLS_DATE_LANGUAGE=ENGLISH'),
            TO_NUMBER(TO_CHAR(v_date, 'DD')),
            TO_NUMBER(TO_CHAR(v_date, 'DDD')),
            CASE
                WHEN v_date = LAST_DAY(v_date) THEN 'Y'
                ELSE 'N'
            END,
            TRUNC(v_date, 'IW') + 6,
            TO_CHAR(v_date, 'IYYY') || '-W' || TO_CHAR(v_date, 'IW'),
            TO_CHAR(v_date, 'FMMONTH',
                    'NLS_DATE_LANGUAGE=ENGLISH'),
            TO_CHAR(v_date, 'FMMONTH YYYY',
                    'NLS_DATE_LANGUAGE=ENGLISH'),
            TO_CHAR(v_date, 'YYYY-MM'),
            TO_NUMBER(TO_CHAR(v_date, 'Q')),
            TO_CHAR(v_date, 'YYYY') || '-Q' || TO_CHAR(v_date, 'Q'),
            TO_NUMBER(TO_CHAR(v_date, 'YYYY')),
            v_holiday,
            CASE
                WHEN (v_date - TRUNC(v_date, 'IW')) BETWEEN 0 AND 4
                    THEN 'Y'
                ELSE 'N'
            END,
            v_festive
        FROM dual
        WHERE NOT EXISTS (
            SELECT 1
            FROM DATE_DIM d
            WHERE d.cal_date = v_date
        );

        v_rows := v_rows + SQL%ROWCOUNT;
        v_date := v_date + 1;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE('PR_LOAD_DATE: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 2. LOAD CUSTOMER_DIM
-- Initial load creates one current SCD2 version per customer.
-- Later incremental ETL will detect MembershipTier changes.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_CUSTOMER
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO CUSTOMER_DIM (
        customer_key,
        customerID,
        customerName,
        gender,
        dateOfBirth,
        registeredDate,
        membershipTier,
        membershipJoinDate,
        effective_start_date,
        effective_end_date,
        is_current_flag
    )
    SELECT
        CUSTOMER_DIM_SEQ.NEXTVAL,
        c.CustomerID,
        c.CustomerName,
        c.Gender,
        c.DateOfBirth,
        c.RegisteredDate,
        c.MembershipTier,
        c.MembershipJoinDate,
        c.RegisteredDate,
        DATE '9999-12-31',
        'Y'
    FROM VW_CUSTOMER c
    WHERE NOT EXISTS (
        SELECT 1
        FROM CUSTOMER_DIM d
        WHERE d.customerID = c.CustomerID
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_CUSTOMER: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 3. LOAD BRANCH_DIM
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_BRANCH
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO BRANCH_DIM (
        branch_key,
        branchID,
        branchName,
        city,
        state,
        openingDate,
        closingDate
    )
    SELECT
        BRANCH_DIM_SEQ.NEXTVAL,
        b.BranchID,
        b.BranchName,
        b.City,
        b.State,
        b.OpeningDate,
        b.ClosingDate
    FROM VW_BRANCH b
    WHERE NOT EXISTS (
        SELECT 1
        FROM BRANCH_DIM d
        WHERE d.branchID = b.BranchID
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_BRANCH: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 4. LOAD STAFF_DIM
-- staff_key = 0 is the special UNKNOWN / NOT_APPLICABLE member.
-- Initial source rows become current SCD2 versions.
-- Later incremental ETL will detect Role / BranchID changes.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_STAFF
AS
    v_rows NUMBER := 0;
BEGIN
    INSERT INTO STAFF_DIM (
        staff_key,
        staffID,
        staffName,
        staffEmail,
        staffPhoneNum,
        role,
        monthlySalary,
        hireDate,
        resignedDate,
        branchID,
        effective_start_date,
        effective_end_date,
        is_current_flag
    )
    SELECT
        0,
        'UNKNOWN',
        'Unknown / Not Applicable',
        'unknown@freshmart.invalid',
        'N/A',
        'ADMIN',
        0,
        DATE '1900-01-01',
        NULL,
        'UNKNOWN',
        DATE '1900-01-01',
        DATE '9999-12-31',
        'Y'
    FROM dual
    WHERE NOT EXISTS (
        SELECT 1
        FROM STAFF_DIM
        WHERE staff_key = 0
    );

    v_rows := v_rows + SQL%ROWCOUNT;

    INSERT INTO STAFF_DIM (
        staff_key,
        staffID,
        staffName,
        staffEmail,
        staffPhoneNum,
        role,
        monthlySalary,
        hireDate,
        resignedDate,
        branchID,
        effective_start_date,
        effective_end_date,
        is_current_flag
    )
    SELECT
        STAFF_DIM_SEQ.NEXTVAL,
        s.StaffID,
        s.StaffName,
        s.StaffEmail,
        s.StaffPhoneNum,
        s.Role,
        s.MonthlySalary,
        s.HireDate,
        s.ResignedDate,
        s.BranchID,
        s.HireDate,
        DATE '9999-12-31',
        'Y'
    FROM VW_STAFF s
    WHERE NOT EXISTS (
        SELECT 1
        FROM STAFF_DIM d
        WHERE d.staffID = s.StaffID
    );

    v_rows := v_rows + SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_STAFF: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 5. LOAD PRODUCT_DIM
-- One PRODUCT_PRICE_HISTORY version becomes one PRODUCT_DIM SCD2 row.
-- ProductName is standardized consistently from the initial load onward.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_PRODUCT
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO PRODUCT_DIM (
        product_key,
        productID,
        productName,
        categoryID,
        categoryName,
        unitMeasure,
        launchDate,
        discontinuedDate,
        standardSellingPrice,
        standardUnitCost,
        effective_start_date,
        effective_end_date,
        is_current_flag
    )
    SELECT
        PRODUCT_DIM_SEQ.NEXTVAL,
        p.ProductID,
        INITCAP(REGEXP_REPLACE(TRIM(p.ProductName), '[[:space:]]+', ' ')),
        p.CategoryID,
        p.CategoryName,
        p.UnitMeasure,
        p.LaunchDate,
        p.DiscontinuedDate,
        p.SellingPrice,
        p.UnitCost,
        p.EffectiveFrom,
        p.EffectiveTo,
        p.IsCurrentFlag
    FROM VW_PRODUCT p
    WHERE NOT EXISTS (
        SELECT 1
        FROM PRODUCT_DIM d
        WHERE d.productID = p.ProductID
          AND d.effective_start_date = p.EffectiveFrom
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_PRODUCT: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 6. LOAD PROMOTION_DIM
-- promotion_key = 0 represents orders without a promotion.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_PROMOTION
AS
    v_rows NUMBER := 0;
BEGIN
    INSERT INTO PROMOTION_DIM (
        promotion_key,
        promotionID,
        promotionName,
        promotionType,
        discountValue,
        startDate,
        endDate,
        campaignChannel,
        budgetAmount
    )
    SELECT
        0,
        'NO_PROMO',
        'No Promotion',
        'FIXED_AMOUNT',
        0,
        DATE '1900-01-01',
        DATE '9999-12-31',
        'ALL',
        0
    FROM dual
    WHERE NOT EXISTS (
        SELECT 1
        FROM PROMOTION_DIM
        WHERE promotion_key = 0
    );

    v_rows := v_rows + SQL%ROWCOUNT;

    INSERT INTO PROMOTION_DIM (
        promotion_key,
        promotionID,
        promotionName,
        promotionType,
        discountValue,
        startDate,
        endDate,
        campaignChannel,
        budgetAmount
    )
    SELECT
        PROMOTION_DIM_SEQ.NEXTVAL,
        p.PromotionID,
        p.PromotionName,
        p.PromotionType,
        p.DiscountValue,
        p.StartDate,
        p.EndDate,
        p.CampaignChannel,
        p.BudgetAmount
    FROM VW_PROMOTION p
    WHERE NOT EXISTS (
        SELECT 1
        FROM PROMOTION_DIM d
        WHERE d.promotionID = p.PromotionID
    );

    v_rows := v_rows + SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_PROMOTION: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 7. LOAD SUPPLIER_DIM
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_SUPPLIER
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO SUPPLIER_DIM (
        supplier_key,
        supplierID,
        supplierName,
        supplierEmail,
        supplierPhoneNum,
        city,
        state
    )
    SELECT
        SUPPLIER_DIM_SEQ.NEXTVAL,
        s.SupplierID,
        s.SupplierName,
        s.SupplierEmail,
        s.SupplierPhoneNum,
        s.City,
        s.State
    FROM VW_SUPPLIER s
    WHERE NOT EXISTS (
        SELECT 1
        FROM SUPPLIER_DIM d
        WHERE d.supplierID = s.SupplierID
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_SUPPLIER: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 8. LOAD SALES_FACT
-- Grain: one completed ORDER_ITEM.
-- SCD2 dimensions are looked up using the order date.
-- NULL StaffID -> staff_key 0.
-- NULL PromotionID -> promotion_key 0.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_SALES
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO SALES_FACT (
        date_key,
        customer_key,
        product_key,
        branch_key,
        staff_key,
        promotion_key,
        orderItemID,
        orderID,
        salesChannel,
        fulfillmentType,
        quantitySold,
        unitSellingPrice,
        unitCost,
        grossSalesAmount,
        discountAmount,
        netSalesAmount,
        costAmount,
        grossProfitAmount
    )
    SELECT
        dd.date_key,
        cd.customer_key,
        pd.product_key,
        bd.branch_key,
        CASE
            WHEN s.StaffID IS NULL THEN 0
            ELSE sd.staff_key
        END,
        CASE
            WHEN s.PromotionID IS NULL THEN 0
            ELSE pmd.promotion_key
        END,
        s.OrderItemID,
        s.OrderID,
        s.SalesChannel,
        s.FulfillmentType,
        s.Quantity,
        s.UnitSellingPrice,
        s.UnitCost,
        s.GrossAmount,
        s.DiscountAmount,
        s.NetAmount,
        s.CostAmount,
        s.GrossProfitAmount
    FROM VW_SALES s
    JOIN DATE_DIM dd
      ON dd.cal_date = s.OrderDate
    JOIN CUSTOMER_DIM cd
      ON cd.customerID = s.CustomerID
     AND s.OrderDate BETWEEN cd.effective_start_date
                         AND cd.effective_end_date
    JOIN PRODUCT_DIM pd
      ON pd.productID = s.ProductID
     AND s.OrderDate BETWEEN pd.effective_start_date
                         AND pd.effective_end_date
    JOIN BRANCH_DIM bd
      ON bd.branchID = s.BranchID
    LEFT JOIN STAFF_DIM sd
      ON sd.staffID = s.StaffID
     AND s.OrderDate BETWEEN sd.effective_start_date
                         AND sd.effective_end_date
    LEFT JOIN PROMOTION_DIM pmd
      ON pmd.promotionID = s.PromotionID
    WHERE NOT EXISTS (
        SELECT 1
        FROM SALES_FACT f
        WHERE f.orderItemID = s.OrderItemID
    )
      AND (s.StaffID IS NULL OR sd.staff_key IS NOT NULL)
      AND (s.PromotionID IS NULL OR pmd.promotion_key IS NOT NULL);

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_SALES: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 9. LOAD PURCHASE_FACT
-- Grain: one purchase-order product line.
-- Product / staff SCD2 versions are looked up using OrderDate.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_PURCHASE
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO PURCHASE_FACT (
        order_date_key,
        received_date_key,
        supplier_key,
        product_key,
        branch_key,
        staff_key,
        purchaseOrderID,
        purchaseStatus,
        quantityOrdered,
        quantityReceived,
        unitPurchaseCost,
        purchaseLineAmount,
        leadTimeDays
    )
    SELECT
        od.date_key,
        rd.date_key,
        sp.supplier_key,
        pd.product_key,
        bd.branch_key,
        sd.staff_key,
        p.PurchaseOrderID,
        p.PurchaseStatus,
        p.QuantityOrdered,
        p.QuantityReceived,
        p.UnitPurchaseCost,
        p.PurchaseLineAmount,
        p.LeadTimeDays
    FROM VW_PURCHASE p
    JOIN DATE_DIM od
      ON od.cal_date = p.OrderDate
    LEFT JOIN DATE_DIM rd
      ON rd.cal_date = p.ReceivedDate
    JOIN SUPPLIER_DIM sp
      ON sp.supplierID = p.SupplierID
    JOIN PRODUCT_DIM pd
      ON pd.productID = p.ProductID
     AND p.OrderDate BETWEEN pd.effective_start_date
                         AND pd.effective_end_date
    JOIN BRANCH_DIM bd
      ON bd.branchID = p.BranchID
    JOIN STAFF_DIM sd
      ON sd.staffID = p.StaffID
     AND p.OrderDate BETWEEN sd.effective_start_date
                         AND sd.effective_end_date
    WHERE NOT EXISTS (
        SELECT 1
        FROM PURCHASE_FACT f
        WHERE f.purchaseOrderID = p.PurchaseOrderID
          AND f.product_key = pd.product_key
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_PURCHASE: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 10. LOAD INVENTORY_FACT
-- Grain: one Product x Branch x Date.
--
-- VW_INVENTORY gives daily movements.
-- This procedure expands each stocked Branch/Product pair across
-- every calendar day and calculates opening / closing balances.
-- It stops at the latest inventory date currently present in OLTP,
-- preventing future 2026 snapshots from being loaded during Task 2(a).
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_INVENTORY
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO INVENTORY_FACT (
        date_key,
        branch_key,
        product_key,
        openingQuantity,
        receivedQuantity,
        soldQuantity,
        returnInQuantity,
        closingQuantity,
        reorderLevel,
        reorderQuantity
    )
    WITH
    max_source_date AS (
        SELECT MAX(InventoryDate) AS max_date
        FROM VW_INVENTORY
    ),
    stocked_pairs AS (
        SELECT DISTINCT
            BranchID,
            ProductID,
            ReorderLevel,
            ReorderQuantity,
            StockedFromDate,
            StockedUntilDate
        FROM VW_INVENTORY
    ),
    daily_rows AS (
        SELECT
            d.cal_date,
            sp.BranchID,
            sp.ProductID,
            sp.ReorderLevel,
            sp.ReorderQuantity,
            NVL(m.ReceivedQuantity, 0) AS ReceivedQuantity,
            NVL(m.SoldQuantity, 0) AS SoldQuantity,
            NVL(m.ReturnInQuantity, 0) AS ReturnInQuantity,
            NVL(m.ReceivedQuantity, 0)
              + NVL(m.ReturnInQuantity, 0)
              - NVL(m.SoldQuantity, 0) AS NetChange
        FROM stocked_pairs sp
        CROSS JOIN max_source_date mx
        JOIN DATE_DIM d
          ON d.cal_date >= sp.StockedFromDate
         AND d.cal_date <= mx.max_date
         AND d.cal_date <= NVL(sp.StockedUntilDate, mx.max_date)
        LEFT JOIN VW_INVENTORY m
          ON m.InventoryDate = d.cal_date
         AND m.BranchID = sp.BranchID
         AND m.ProductID = sp.ProductID
    ),
    balances AS (
        SELECT
            dr.*,
            NVL(
                SUM(NetChange) OVER (
                    PARTITION BY BranchID, ProductID
                    ORDER BY cal_date
                    ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                ),
                0
            ) AS OpeningQuantity,
            SUM(NetChange) OVER (
                PARTITION BY BranchID, ProductID
                ORDER BY cal_date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS ClosingQuantity
        FROM daily_rows dr
    )
    SELECT
        dd.date_key,
        bd.branch_key,
        pd.product_key,
        b.OpeningQuantity,
        b.ReceivedQuantity,
        b.SoldQuantity,
        b.ReturnInQuantity,
        b.ClosingQuantity,
        b.ReorderLevel,
        b.ReorderQuantity
    FROM balances b
    JOIN DATE_DIM dd
      ON dd.cal_date = b.cal_date
    JOIN BRANCH_DIM bd
      ON bd.branchID = b.BranchID
    JOIN PRODUCT_DIM pd
      ON pd.productID = b.ProductID
     AND b.cal_date BETWEEN pd.effective_start_date
                        AND pd.effective_end_date
    WHERE NOT EXISTS (
        SELECT 1
        FROM INVENTORY_FACT f
        WHERE f.date_key = dd.date_key
          AND f.branch_key = bd.branch_key
          AND f.product_key = pd.product_key
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_INVENTORY: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 11. LOAD PRODUCT_RATING_FACT
-- Grain: one ORDER_ITEM_RATINGS row.
-- Customer and Product SCD2 versions are looked up using RatingDate.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_RATING
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO PRODUCT_RATING_FACT (
        rating_date_key,
        customer_key,
        product_key,
        branch_key,
        ratingID,
        orderID,
        orderItemID,
        ratingScore
    )
    SELECT
        dd.date_key,
        cd.customer_key,
        pd.product_key,
        bd.branch_key,
        r.RatingID,
        r.OrderID,
        r.OrderItemID,
        r.RatingScore
    FROM VW_RATING r
    JOIN DATE_DIM dd
      ON dd.cal_date = r.RatingDate
    JOIN CUSTOMER_DIM cd
      ON cd.customerID = r.CustomerID
     AND r.RatingDate BETWEEN cd.effective_start_date
                          AND cd.effective_end_date
    JOIN PRODUCT_DIM pd
      ON pd.productID = r.ProductID
     AND r.RatingDate BETWEEN pd.effective_start_date
                          AND pd.effective_end_date
    JOIN BRANCH_DIM bd
      ON bd.branchID = r.BranchID
    WHERE NOT EXISTS (
        SELECT 1
        FROM PRODUCT_RATING_FACT f
        WHERE f.ratingID = r.RatingID
    );

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_RATING: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 12. LOAD RETURN_FACT
-- Grain: one RETURN_ITEMS row.
-- Customer/Product versions are tied to the original sale date.
-- Staff version is tied to the return request date.
-- NULL return StaffID -> staff_key 0.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_LOAD_RETURN
AS
    v_rows NUMBER;
BEGIN
    INSERT INTO RETURN_FACT (
        request_date_key,
        processed_date_key,
        customer_key,
        product_key,
        branch_key,
        staff_key,
        returnItemID,
        returnID,
        orderID,
        orderItemID,
        returnReason,
        resolutionType,
        quantityReturned,
        refundAmount,
        daysFromSaleToReturn
    )
    SELECT
        rd.date_key,
        pdte.date_key,
        cd.customer_key,
        prod.product_key,
        bd.branch_key,
        CASE
            WHEN r.StaffID IS NULL THEN 0
            ELSE sd.staff_key
        END,
        r.ReturnItemID,
        r.ReturnID,
        r.OrderID,
        r.OrderItemID,
        r.ReturnReason,
        r.ResolutionType,
        r.QuantityReturned,
        r.RefundAmount,
        r.DaysFromSaleToReturn
    FROM VW_RETURN r
    JOIN DATE_DIM rd
      ON rd.cal_date = r.RequestDate
    LEFT JOIN DATE_DIM pdte
      ON pdte.cal_date = r.ProcessedDate
    JOIN CUSTOMER_DIM cd
      ON cd.customerID = r.CustomerID
     AND r.OriginalOrderDate BETWEEN cd.effective_start_date
                                 AND cd.effective_end_date
    JOIN PRODUCT_DIM prod
      ON prod.productID = r.ProductID
     AND r.OriginalOrderDate BETWEEN prod.effective_start_date
                                 AND prod.effective_end_date
    JOIN BRANCH_DIM bd
      ON bd.branchID = r.BranchID
    LEFT JOIN STAFF_DIM sd
      ON sd.staffID = r.StaffID
     AND r.RequestDate BETWEEN sd.effective_start_date
                           AND sd.effective_end_date
    WHERE NOT EXISTS (
        SELECT 1
        FROM RETURN_FACT f
        WHERE f.returnItemID = r.ReturnItemID
    )
      AND (r.StaffID IS NULL OR sd.staff_key IS NOT NULL);

    v_rows := SQL%ROWCOUNT;
    DBMS_OUTPUT.PUT_LINE('PR_LOAD_RETURN: ' || v_rows || ' row(s) inserted.');
END;
/
SHOW ERRORS


-- ============================================================
-- 13. MASTER INITIAL ETL PROCEDURE
--
-- Correct load order:
--   DATE -> Dimensions -> Facts
--
-- A single COMMIT is issued only after the complete initial load.
-- If any procedure fails, the complete ETL transaction is rolled back.
-- ============================================================

CREATE OR REPLACE PROCEDURE PR_INITIAL_ETL
AS
BEGIN
    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('FRESHMART INITIAL ETL STARTED');
    DBMS_OUTPUT.PUT_LINE('========================================');

    -- Dimensions first
    PR_LOAD_DATE;
    PR_LOAD_CUSTOMER;
    PR_LOAD_BRANCH;
    PR_LOAD_STAFF;
    PR_LOAD_PRODUCT;
    PR_LOAD_PROMOTION;
    PR_LOAD_SUPPLIER;

    -- Facts after all required dimensions exist
    PR_LOAD_SALES;
    PR_LOAD_PURCHASE;
    PR_LOAD_INVENTORY;
    PR_LOAD_RATING;
    PR_LOAD_RETURN;

    COMMIT;

    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('FRESHMART INITIAL ETL COMPLETED');
    DBMS_OUTPUT.PUT_LINE('========================================');

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('INITIAL ETL FAILED.');
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLERRM);
        RAISE;
END;
/
SHOW ERRORS


PROMPT
PROMPT ============================================================
PROMPT PROCEDURE CREATION STATUS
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


PROMPT
PROMPT ============================================================
PROMPT PROCEDURES DEFINED.
PROMPT No ETL has been executed yet.
PROMPT Next step: run 06_initial_etl.sql
PROMPT ============================================================
