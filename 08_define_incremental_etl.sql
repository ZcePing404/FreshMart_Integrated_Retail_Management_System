SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
WHENEVER SQLERROR CONTINUE NONE

PROMPT
PROMPT ============================================================
PROMPT CREATE INCREMENTAL ETL PROCEDURES 
PROMPT ============================================================

-- ============================================================
-- Helper function: clean and format Malaysian phone number
-- Format: +6010-6283345
-- ============================================================
CREATE OR REPLACE FUNCTION clean_phone(p_phone IN VARCHAR2)
RETURN VARCHAR2
IS
    v_clean VARCHAR2(30);
BEGIN
    -- Remove all non-digit characters
    v_clean := REGEXP_REPLACE(p_phone, '[^0-9]', '');

    -- Convert local Malaysian format (e.g. 0106283345)
    -- to international format (e.g. +60106283345)
    IF SUBSTR(v_clean, 1, 1) = '0' THEN
        v_clean := '6' || v_clean;
    END IF;

    -- Format as +6010-6283345
    IF LENGTH(v_clean) >= 10 THEN
        v_clean := '+' || SUBSTR(v_clean, 1, 4)
                       || '-' || SUBSTR(v_clean, 5);
    END IF;

    RETURN v_clean;
END;
/
SHOW ERRORS

-- ============================================================
-- 1. PR_INCREMENTAL_CUSTOMER
--    Type 2 SCD for MembershipTier changes, with cleaning.
--    Invalid DOB -> placeholder '1900-01-01'.
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_CUSTOMER
AS
    v_rows_insert NUMBER := 0;
    v_rows_update NUMBER := 0;
BEGIN
    -- Loop through each customer in the source view
    FOR rec IN (SELECT * FROM VW_CUSTOMER) LOOP
        DECLARE
            v_current CUSTOMER_DIM%ROWTYPE;
            v_found BOOLEAN := FALSE;
            v_cleaned_name VARCHAR2(120);
            v_dob DATE;
        BEGIN
            -- Clean data
            v_cleaned_name := INITCAP(TRIM(rec.CustomerName));

            -- Handle invalid DOB: future or NULL -> set placeholder
            IF rec.DateOfBirth > SYSDATE OR rec.DateOfBirth IS NULL THEN
                v_dob := DATE '1900-01-01';   -- placeholder for unknown/invalid

            ELSE
                v_dob := rec.DateOfBirth;
            END IF;

            -- Get current SCD2 row (is_current_flag = 'Y')
            BEGIN
                SELECT * INTO v_current
                FROM CUSTOMER_DIM
                WHERE customerID = rec.CustomerID
                  AND is_current_flag = 'Y';
                v_found := TRUE;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    v_found := FALSE;
            END;

            IF NOT v_found THEN
                -- New customer: insert with registeredDate as start
                INSERT INTO CUSTOMER_DIM (
                    customer_key, customerID, customerName, gender, dateOfBirth,
                    registeredDate, membershipTier, membershipJoinDate,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    CUSTOMER_DIM_SEQ.NEXTVAL,
                    rec.CustomerID, v_cleaned_name, rec.Gender, v_dob,
                    rec.RegisteredDate, rec.MembershipTier, rec.MembershipJoinDate,
                    rec.RegisteredDate, DATE '9999-12-31', 'Y'
                );
                v_rows_insert := v_rows_insert + 1;
            ELSE
                -- Check if tier changed
                IF v_current.membershipTier <> rec.MembershipTier THEN
                    -- Expire current version
                    UPDATE CUSTOMER_DIM
                    SET effective_end_date = SYSDATE - 1,
                        is_current_flag = 'N'
                    WHERE customer_key = v_current.customer_key;

                    -- Insert new version with SYSDATE as start
                    INSERT INTO CUSTOMER_DIM (
                        customer_key, customerID, customerName, gender, dateOfBirth,
                        registeredDate, membershipTier, membershipJoinDate,
                        effective_start_date, effective_end_date, is_current_flag
                    )
                    VALUES (
                        CUSTOMER_DIM_SEQ.NEXTVAL,
                        rec.CustomerID, v_cleaned_name, rec.Gender, v_dob,
                        rec.RegisteredDate, rec.MembershipTier, rec.MembershipJoinDate,
                        SYSDATE, DATE '9999-12-31', 'Y'
                    );
                    v_rows_update := v_rows_update + 1;
                END IF;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE('PR_INCREMENTAL_CUSTOMER: ' || v_rows_insert || ' new, ' || v_rows_update || ' updated.');
END;
/
SHOW ERRORS

-- ============================================================
-- 2. PR_INCREMENTAL_STAFF
--    Type 2 SCD for Role or BranchID changes, with cleaning.
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_STAFF
AS
    v_rows_insert NUMBER := 0;
    v_rows_update NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_STAFF) LOOP
        DECLARE
            v_current STAFF_DIM%ROWTYPE;
            v_found BOOLEAN := FALSE;
            v_cleaned_phone VARCHAR2(30);
        BEGIN
            v_cleaned_phone := clean_phone(rec.StaffPhoneNum);

            BEGIN
                SELECT * INTO v_current
                FROM STAFF_DIM
                WHERE staffID = rec.StaffID
                  AND is_current_flag = 'Y';
                v_found := TRUE;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    v_found := FALSE;
            END;

            IF NOT v_found THEN
                -- New staff
                INSERT INTO STAFF_DIM (
                    staff_key, staffID, staffName, staffEmail, staffPhoneNum,
                    role, hireDate, resignedDate, branchID,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    STAFF_DIM_SEQ.NEXTVAL,
                    rec.StaffID, rec.StaffName, rec.StaffEmail, v_cleaned_phone,
                    rec.Role, rec.HireDate, rec.ResignedDate, rec.BranchID,
                    rec.HireDate, DATE '9999-12-31', 'Y'
                );
                v_rows_insert := v_rows_insert + 1;
            ELSE
                -- Check for changes in Role or BranchID
                IF v_current.role <> rec.Role OR v_current.branchID <> rec.BranchID THEN
                    -- Expire old version
                    UPDATE STAFF_DIM
                    SET effective_end_date = SYSDATE - 1,
                        is_current_flag = 'N'
                    WHERE staff_key = v_current.staff_key;

                    -- Insert new version
                    INSERT INTO STAFF_DIM (
                        staff_key, staffID, staffName, staffEmail, staffPhoneNum,
                        role, hireDate, resignedDate, branchID,
                        effective_start_date, effective_end_date, is_current_flag
                    )
                    VALUES (
                        STAFF_DIM_SEQ.NEXTVAL,
                        rec.StaffID, rec.StaffName, rec.StaffEmail, v_cleaned_phone,
                        rec.Role, rec.HireDate, rec.ResignedDate, rec.BranchID,
                        SYSDATE, DATE '9999-12-31', 'Y'
                    );
                    v_rows_update := v_rows_update + 1;
                END IF;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE('PR_INCREMENTAL_STAFF: ' || v_rows_insert || ' new, ' || v_rows_update || ' updated.');
END;
/
SHOW ERRORS

-- ============================================================
-- 3. PR_INCREMENTAL_PRODUCT
--    Type 2 SCD for new price/cost versions.
--    Cleans ProductName (but not directly used; we clean on load).
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_PRODUCT
AS
    v_rows_insert NUMBER := 0;
BEGIN
    -- For each new price version in VW_PRODUCT that is not yet in PRODUCT_DIM
    FOR rec IN (
        SELECT p.*
        FROM VW_PRODUCT p
        WHERE NOT EXISTS (
            SELECT 1
            FROM PRODUCT_DIM d
            WHERE d.productID = p.ProductID
              AND d.effective_start_date = p.EffectiveFrom
        )
    ) LOOP
        DECLARE
            v_old_current PRODUCT_DIM%ROWTYPE;
            v_found BOOLEAN := FALSE;
        BEGIN
            -- Find the current row for this product (if any)
            BEGIN
                SELECT * INTO v_old_current
                FROM PRODUCT_DIM
                WHERE productID = rec.ProductID
                  AND is_current_flag = 'Y';
                v_found := TRUE;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    v_found := FALSE;
            END;

            -- If there is an old current, expire it
            IF v_found THEN
                UPDATE PRODUCT_DIM
                SET effective_end_date = rec.EffectiveFrom - 1,
                    is_current_flag = 'N'
                WHERE product_key = v_old_current.product_key;
            END IF;

            -- Insert the new version
            INSERT INTO PRODUCT_DIM (
                product_key, productID, productName, categoryID, categoryName,
                unitMeasure, launchDate, discontinuedDate,
                standardSellingPrice, standardUnitCost,
                effective_start_date, effective_end_date, is_current_flag
            )
            VALUES (
                PRODUCT_DIM_SEQ.NEXTVAL,
                rec.ProductID,
                INITCAP(TRIM(rec.ProductName)),
                rec.CategoryID,
                rec.CategoryName,
                rec.UnitMeasure,
                rec.LaunchDate,
                rec.DiscontinuedDate,
                rec.SellingPrice,
                rec.UnitCost,
                rec.EffectiveFrom,
                rec.EffectiveTo,
                rec.IsCurrentFlag
            );

            v_rows_insert := v_rows_insert + 1;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE('PR_INCREMENTAL_PRODUCT: ' || v_rows_insert || ' new version(s) inserted.');
END;
/
SHOW ERRORS

-- ============================================================
-- 4. PR_INCREMENTAL_BRANCH (Non-SCD, update with cleaning)
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_BRANCH
AS
    v_rows NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_BRANCH) LOOP
        -- Clean city and state
        UPDATE BRANCH_DIM
        SET branchName = rec.BranchName,
            city = INITCAP(TRIM(REGEXP_REPLACE(rec.City, '\s+', ' '))),
            state = INITCAP(TRIM(REGEXP_REPLACE(rec.State, '\s+', ' '))),
            openingDate = rec.OpeningDate,
            closingDate = rec.ClosingDate
        WHERE branchID = rec.BranchID
          AND (branchName <> rec.BranchName
               OR city <> INITCAP(TRIM(REGEXP_REPLACE(rec.City, '\s+', ' ')))
               OR state <> INITCAP(TRIM(REGEXP_REPLACE(rec.State, '\s+', ' ')))
               OR openingDate <> rec.OpeningDate
               OR (closingDate IS NULL AND rec.ClosingDate IS NOT NULL)
               OR (closingDate IS NOT NULL AND rec.ClosingDate IS NULL)
               OR (closingDate IS NOT NULL AND rec.ClosingDate IS NOT NULL AND closingDate <> rec.ClosingDate)
              );
        v_rows := v_rows + SQL%ROWCOUNT;
    END LOOP;
    DBMS_OUTPUT.PUT_LINE('PR_INCREMENTAL_BRANCH: ' || v_rows || ' row(s) updated.');
END;
/
SHOW ERRORS

-- ============================================================
-- 5. PR_INCREMENTAL_SUPPLIER (Non-SCD, update with cleaning)
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_SUPPLIER
AS
    v_rows NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_SUPPLIER) LOOP
        DECLARE
            v_email VARCHAR2(150);
        BEGIN
            -- Basic email validation: must contain '@' and '.'
            -- If email is invalid, set to a placeholder
            IF rec.SupplierEmail LIKE '%@%.%' THEN
                v_email := rec.SupplierEmail;
            ELSE
                v_email := 'INVALID_EMAIL';   -- placeholder for invalid format
            END IF;

            UPDATE SUPPLIER_DIM
            SET supplierName = rec.SupplierName,
                supplierEmail = v_email,
                supplierPhoneNum = clean_phone(rec.SupplierPhoneNum),
                city = INITCAP(TRIM(REGEXP_REPLACE(rec.City, '\s+', ' '))),
                state = INITCAP(TRIM(REGEXP_REPLACE(rec.State, '\s+', ' ')))
            WHERE supplierID = rec.SupplierID
              AND (supplierName <> rec.SupplierName
                   OR supplierEmail <> v_email
                   OR supplierPhoneNum <> clean_phone(rec.SupplierPhoneNum)
                   OR city <> INITCAP(TRIM(REGEXP_REPLACE(rec.City, '\s+', ' ')))
                   OR state <> INITCAP(TRIM(REGEXP_REPLACE(rec.State, '\s+', ' ')))
                  );
            v_rows := v_rows + SQL%ROWCOUNT;
        END;
    END LOOP;
    DBMS_OUTPUT.PUT_LINE('PR_INCREMENTAL_SUPPLIER: ' || v_rows || ' row(s) updated.');
END;
/
SHOW ERRORS

-- ============================================================
-- 6. PR_INCREMENTAL_ETL (Master)
--    Runs all dimension updates first, then fact loads.
-- ============================================================
CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_ETL
AS
BEGIN
    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('FRESHMART INCREMENTAL ETL STARTED');
    DBMS_OUTPUT.PUT_LINE('========================================');

    -- 1. Update dimensions (SCD + non-SCD)
    PR_INCREMENTAL_CUSTOMER;
    PR_INCREMENTAL_STAFF;
    PR_INCREMENTAL_PRODUCT;
    PR_INCREMENTAL_BRANCH;
    PR_INCREMENTAL_SUPPLIER;

    -- 2. Load facts (reuse existing procedures)
    PR_LOAD_PROMOTION;
    PR_LOAD_SALES;
    PR_LOAD_PURCHASE;
    PR_LOAD_INVENTORY;
    PR_LOAD_RATING;
    PR_LOAD_RETURN;

    COMMIT;

    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('FRESHMART INCREMENTAL ETL COMPLETED');
    DBMS_OUTPUT.PUT_LINE('========================================');

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('INCREMENTAL ETL FAILED.');
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLERRM);
        RAISE;
END;
/
SHOW ERRORS

PROMPT
PROMPT ============================================================
PROMPT INCREMENTAL PROCEDURES CREATED
PROMPT ============================================================