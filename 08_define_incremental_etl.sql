SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
WHENEVER SQLERROR CONTINUE NONE

PROMPT
PROMPT CREATE INCREMENTAL ETL PROCEDURES
PROMPT ============================================================

-- ================================================================
-- COMMON CLEANING FUNCTION
-- ================================================================
-- Normalizes Malaysian phone values to the same +60xx-xxxxxxx style
-- used by the OLTP data. This is stronger scrubbing for dirty
-- subsequent data while remaining compatible with the initial load.

CREATE OR REPLACE FUNCTION clean_phone(p_phone IN VARCHAR2)
RETURN VARCHAR2
IS
    v_clean VARCHAR2(30);
BEGIN
    IF p_phone IS NULL THEN
        RETURN NULL;
    END IF;

    v_clean := REGEXP_REPLACE(p_phone, '[^0-9]', '');

    IF SUBSTR(v_clean, 1, 1) = '0' THEN
        v_clean := '6' || v_clean;
    END IF;

    IF LENGTH(v_clean) >= 10 THEN
        v_clean := '+' || SUBSTR(v_clean, 1, 4)
                       || '-' || SUBSTR(v_clean, 5);
    END IF;

    RETURN v_clean;
END;
/
SHOW ERRORS


-- ================================================================
-- PR_INCREMENTAL_CUSTOMER
-- ================================================================
-- CUSTOMER_DIM is SCD Type 2 for MembershipTier.
-- Initial-load cleansing standards are reused:
--   * CustomerName     -> trim/collapse spaces + INITCAP
--   * Gender           -> UPPER/TRIM
--   * MembershipTier   -> UPPER/TRIM
-- Additional subsequent-data handling:
--   * Future/NULL DOB  -> DATE '1900-01-01'
--   * Tier changes     -> new SCD2 version effective 01-JAN-2026
-- Non-SCD customer corrections are applied to the current version.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_CUSTOMER
AS
    c_batch_start CONSTANT DATE := DATE '2026-01-01';
    v_rows_new    NUMBER := 0;
    v_rows_scd    NUMBER := 0;
    v_rows_type1  NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_CUSTOMER) LOOP
        DECLARE
            v_current       CUSTOMER_DIM%ROWTYPE;
            v_found         BOOLEAN := FALSE;
            v_name          VARCHAR2(120);
            v_gender        VARCHAR2(30);
            v_tier          VARCHAR2(30);
            v_dob           DATE;
        BEGIN
            v_name   := INITCAP(REGEXP_REPLACE(TRIM(rec.CustomerName), '[[:space:]]+', ' '));
            v_gender := UPPER(TRIM(rec.Gender));
            v_tier   := UPPER(TRIM(rec.MembershipTier));

            IF rec.DateOfBirth IS NULL OR rec.DateOfBirth > SYSDATE THEN
                v_dob := DATE '1900-01-01';
            ELSE
                v_dob := rec.DateOfBirth;
            END IF;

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
                INSERT INTO CUSTOMER_DIM (
                    customer_key, customerID, customerName, gender, dateOfBirth,
                    registeredDate, membershipTier, membershipJoinDate,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    CUSTOMER_DIM_SEQ.NEXTVAL,
                    rec.CustomerID, v_name, v_gender, v_dob,
                    rec.RegisteredDate, v_tier, rec.MembershipJoinDate,
                    rec.RegisteredDate, DATE '9999-12-31', 'Y'
                );
                v_rows_new := v_rows_new + 1;

            ELSIF NVL(v_current.membershipTier, '~') <> NVL(v_tier, '~') THEN
                -- The source has no TierChangeDate. For this assignment's
                -- 2026 subsequent batch, tier changes take effect 01-JAN-2026.
                UPDATE CUSTOMER_DIM
                SET effective_end_date = c_batch_start - 1,
                    is_current_flag = 'N'
                WHERE customer_key = v_current.customer_key;

                INSERT INTO CUSTOMER_DIM (
                    customer_key, customerID, customerName, gender, dateOfBirth,
                    registeredDate, membershipTier, membershipJoinDate,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    CUSTOMER_DIM_SEQ.NEXTVAL,
                    rec.CustomerID, v_name, v_gender, v_dob,
                    rec.RegisteredDate, v_tier, rec.MembershipJoinDate,
                    c_batch_start, DATE '9999-12-31', 'Y'
                );
                v_rows_scd := v_rows_scd + 1;

            ELSE
                -- Type 1 / maintenance attributes: retain the same SCD version
                -- but apply cleansing/corrections to the current record.
                UPDATE CUSTOMER_DIM
                SET customerName = v_name,
                    gender = v_gender,
                    dateOfBirth = v_dob,
                    registeredDate = rec.RegisteredDate,
                    membershipJoinDate = rec.MembershipJoinDate
                WHERE customer_key = v_current.customer_key
                  AND (
                        NVL(customerName, '~') <> NVL(v_name, '~')
                     OR NVL(gender, '~') <> NVL(v_gender, '~')
                     OR NVL(dateOfBirth, DATE '1900-01-01') <> NVL(v_dob, DATE '1900-01-01')
                     OR NVL(registeredDate, DATE '1900-01-01') <> NVL(rec.RegisteredDate, DATE '1900-01-01')
                     OR NVL(membershipJoinDate, DATE '1900-01-01') <> NVL(rec.MembershipJoinDate, DATE '1900-01-01')
                  );
                v_rows_type1 := v_rows_type1 + SQL%ROWCOUNT;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE(
        'PR_INCREMENTAL_CUSTOMER: ' || v_rows_new || ' new, ' ||
        v_rows_scd || ' SCD2 change(s), ' || v_rows_type1 || ' Type1 correction(s).'
    );
END;
/
SHOW ERRORS


-- ================================================================
-- PR_INCREMENTAL_STAFF
-- ================================================================
-- STAFF_DIM is SCD Type 2 for Role, BranchID and MonthlySalary.
-- Initial-load cleansing standards are reused for name/email/role.
-- Phone receives stronger scrubbing through CLEAN_PHONE.
-- ResignedDate and contact corrections are Type 1 maintenance changes.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_STAFF
AS
    c_batch_start CONSTANT DATE := DATE '2026-01-01';
    v_rows_new    NUMBER := 0;
    v_rows_scd    NUMBER := 0;
    v_rows_type1  NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_STAFF) LOOP
        DECLARE
            v_current       STAFF_DIM%ROWTYPE;
            v_found         BOOLEAN := FALSE;
            v_name          VARCHAR2(120);
            v_email         VARCHAR2(150);
            v_phone         VARCHAR2(30);
            v_role          VARCHAR2(30);
            v_change_date   DATE;
        BEGIN
            v_name  := INITCAP(REGEXP_REPLACE(TRIM(rec.StaffName), '[[:space:]]+', ' '));
            v_email := LOWER(TRIM(rec.StaffEmail));
            v_phone := clean_phone(rec.StaffPhoneNum);
            v_role  := UPPER(TRIM(rec.Role));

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
                INSERT INTO STAFF_DIM (
                    staff_key, staffID, staffName, staffEmail, staffPhoneNum,
                    role, monthlySalary, hireDate, resignedDate, branchID,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    STAFF_DIM_SEQ.NEXTVAL,
                    rec.StaffID, v_name, v_email, v_phone,
                    v_role, rec.MonthlySalary, rec.HireDate, rec.ResignedDate, rec.BranchID,
                    rec.HireDate, DATE '9999-12-31', 'Y'
                );
                v_rows_new := v_rows_new + 1;

            ELSIF NVL(v_current.role, '~') <> NVL(v_role, '~')
               OR NVL(v_current.branchID, '~') <> NVL(rec.BranchID, '~')
               OR NVL(v_current.monthlySalary, -1) <> NVL(rec.MonthlySalary, -1) THEN

                v_change_date := GREATEST(c_batch_start, rec.HireDate);

                UPDATE STAFF_DIM
                SET effective_end_date = v_change_date - 1,
                    is_current_flag = 'N'
                WHERE staff_key = v_current.staff_key;

                INSERT INTO STAFF_DIM (
                    staff_key, staffID, staffName, staffEmail, staffPhoneNum,
                    role, monthlySalary, hireDate, resignedDate, branchID,
                    effective_start_date, effective_end_date, is_current_flag
                )
                VALUES (
                    STAFF_DIM_SEQ.NEXTVAL,
                    rec.StaffID, v_name, v_email, v_phone,
                    v_role, rec.MonthlySalary, rec.HireDate, rec.ResignedDate, rec.BranchID,
                    v_change_date, DATE '9999-12-31', 'Y'
                );
                v_rows_scd := v_rows_scd + 1;

            ELSE
                -- Resignation and contact corrections do not create a new SCD2 row.
                UPDATE STAFF_DIM
                SET staffName = v_name,
                    staffEmail = v_email,
                    staffPhoneNum = v_phone,
                    resignedDate = rec.ResignedDate
                WHERE staff_key = v_current.staff_key
                  AND (
                        NVL(staffName, '~') <> NVL(v_name, '~')
                     OR NVL(staffEmail, '~') <> NVL(v_email, '~')
                     OR NVL(staffPhoneNum, '~') <> NVL(v_phone, '~')
                     OR NVL(resignedDate, DATE '1900-01-01') <> NVL(rec.ResignedDate, DATE '1900-01-01')
                  );
                v_rows_type1 := v_rows_type1 + SQL%ROWCOUNT;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE(
        'PR_INCREMENTAL_STAFF: ' || v_rows_new || ' new, ' ||
        v_rows_scd || ' SCD2 change(s), ' || v_rows_type1 || ' Type1 correction(s).'
    );
END;
/
SHOW ERRORS


-- ================================================================
-- PR_INCREMENTAL_PRODUCT
-- ================================================================
-- PRODUCT_DIM is SCD Type 2 by source price/cost EffectiveFrom.
-- New product price versions are loaded chronologically. Cleaning is
-- kept consistent with PR_LOAD_PRODUCT from the initial ETL.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_PRODUCT
AS
    v_rows_insert NUMBER := 0;
BEGIN
    FOR rec IN (
        SELECT p.*
        FROM VW_PRODUCT p
        WHERE NOT EXISTS (
            SELECT 1
            FROM PRODUCT_DIM d
            WHERE d.productID = p.ProductID
              AND d.effective_start_date = p.EffectiveFrom
        )
        ORDER BY p.ProductID, p.EffectiveFrom
    ) LOOP
        DECLARE
            v_old_current PRODUCT_DIM%ROWTYPE;
            v_found       BOOLEAN := FALSE;
        BEGIN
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

            IF v_found THEN
                UPDATE PRODUCT_DIM
                SET effective_end_date = rec.EffectiveFrom - 1,
                    is_current_flag = 'N'
                WHERE product_key = v_old_current.product_key;
            END IF;

            INSERT INTO PRODUCT_DIM (
                product_key, productID, productName, categoryID, categoryName,
                unitMeasure, launchDate, discontinuedDate,
                standardSellingPrice, standardUnitCost,
                effective_start_date, effective_end_date, is_current_flag
            )
            VALUES (
                PRODUCT_DIM_SEQ.NEXTVAL,
                rec.ProductID,
                INITCAP(REGEXP_REPLACE(TRIM(rec.ProductName), '[[:space:]]+', ' ')),
                rec.CategoryID,
                INITCAP(REGEXP_REPLACE(TRIM(rec.CategoryName), '[[:space:]]+', ' ')),
                UPPER(TRIM(rec.UnitMeasure)),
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


-- ================================================================
-- PR_INCREMENTAL_BRANCH
-- ================================================================
-- BRANCH_DIM is non-SCD. It uses the same basic cleaning as the
-- initial load and can also insert a branch if a new source row appears.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_BRANCH
AS
    v_rows_update NUMBER := 0;
    v_rows_insert NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_BRANCH) LOOP
        DECLARE
            v_name  VARCHAR2(120);
            v_city  VARCHAR2(100);
            v_state VARCHAR2(100);
            v_exists NUMBER;
        BEGIN
            v_name  := INITCAP(REGEXP_REPLACE(TRIM(rec.BranchName), '[[:space:]]+', ' '));
            v_city  := INITCAP(REGEXP_REPLACE(TRIM(rec.City), '[[:space:]]+', ' '));
            v_state := INITCAP(REGEXP_REPLACE(TRIM(rec.State), '[[:space:]]+', ' '));

            UPDATE BRANCH_DIM
            SET branchName = v_name,
                city = v_city,
                state = v_state,
                openingDate = rec.OpeningDate,
                closingDate = rec.ClosingDate
            WHERE branchID = rec.BranchID
              AND (
                    NVL(branchName, '~') <> NVL(v_name, '~')
                 OR NVL(city, '~') <> NVL(v_city, '~')
                 OR NVL(state, '~') <> NVL(v_state, '~')
                 OR NVL(openingDate, DATE '1900-01-01') <> NVL(rec.OpeningDate, DATE '1900-01-01')
                 OR NVL(closingDate, DATE '9999-12-31') <> NVL(rec.ClosingDate, DATE '9999-12-31')
              );

            IF SQL%ROWCOUNT > 0 THEN
                v_rows_update := v_rows_update + SQL%ROWCOUNT;
            ELSE
                SELECT COUNT(*) INTO v_exists
                FROM BRANCH_DIM
                WHERE branchID = rec.BranchID;

                IF v_exists = 0 THEN
                    INSERT INTO BRANCH_DIM (
                        branch_key, branchID, branchName, city, state,
                        openingDate, closingDate
                    )
                    VALUES (
                        BRANCH_DIM_SEQ.NEXTVAL, rec.BranchID, v_name, v_city, v_state,
                        rec.OpeningDate, rec.ClosingDate
                    );
                    v_rows_insert := v_rows_insert + 1;
                END IF;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE(
        'PR_INCREMENTAL_BRANCH: ' || v_rows_insert || ' new, ' ||
        v_rows_update || ' updated.'
    );
END;
/
SHOW ERRORS


-- ================================================================
-- PR_INCREMENTAL_SUPPLIER
-- ================================================================
-- SUPPLIER_DIM is non-SCD. Initial cleaning standards are reused,
-- while malformed incoming email is additionally validated and
-- replaced with a controlled placeholder.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_SUPPLIER
AS
    v_rows_update NUMBER := 0;
    v_rows_insert NUMBER := 0;
BEGIN
    FOR rec IN (SELECT * FROM VW_SUPPLIER) LOOP
        DECLARE
            v_name   VARCHAR2(150);
            v_email  VARCHAR2(150);
            v_phone  VARCHAR2(30);
            v_city   VARCHAR2(100);
            v_state  VARCHAR2(100);
            v_exists NUMBER;
        BEGIN
            v_name  := INITCAP(REGEXP_REPLACE(TRIM(rec.SupplierName), '[[:space:]]+', ' '));
            v_phone := clean_phone(rec.SupplierPhoneNum);
            v_city  := INITCAP(REGEXP_REPLACE(TRIM(rec.City), '[[:space:]]+', ' '));
            v_state := INITCAP(REGEXP_REPLACE(TRIM(rec.State), '[[:space:]]+', ' '));

            IF REGEXP_LIKE(LOWER(TRIM(rec.SupplierEmail)),
                           '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') THEN
                v_email := LOWER(TRIM(rec.SupplierEmail));
            ELSE
                v_email := 'invalid@freshmart.invalid';
            END IF;

            UPDATE SUPPLIER_DIM
            SET supplierName = v_name,
                supplierEmail = v_email,
                supplierPhoneNum = v_phone,
                city = v_city,
                state = v_state
            WHERE supplierID = rec.SupplierID
              AND (
                    NVL(supplierName, '~') <> NVL(v_name, '~')
                 OR NVL(supplierEmail, '~') <> NVL(v_email, '~')
                 OR NVL(supplierPhoneNum, '~') <> NVL(v_phone, '~')
                 OR NVL(city, '~') <> NVL(v_city, '~')
                 OR NVL(state, '~') <> NVL(v_state, '~')
              );

            IF SQL%ROWCOUNT > 0 THEN
                v_rows_update := v_rows_update + SQL%ROWCOUNT;
            ELSE
                SELECT COUNT(*) INTO v_exists
                FROM SUPPLIER_DIM
                WHERE supplierID = rec.SupplierID;

                IF v_exists = 0 THEN
                    INSERT INTO SUPPLIER_DIM (
                        supplier_key, supplierID, supplierName, supplierEmail,
                        supplierPhoneNum, city, state
                    )
                    VALUES (
                        SUPPLIER_DIM_SEQ.NEXTVAL, rec.SupplierID, v_name, v_email,
                        v_phone, v_city, v_state
                    );
                    v_rows_insert := v_rows_insert + 1;
                END IF;
            END IF;
        END;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE(
        'PR_INCREMENTAL_SUPPLIER: ' || v_rows_insert || ' new, ' ||
        v_rows_update || ' updated.'
    );
END;
/
SHOW ERRORS


-- ================================================================
-- PR_INCREMENTAL_ETL (MASTER)
-- ================================================================
-- Dimensions are processed before facts. The same fact procedures
-- used by the initial ETL are reused so surrogate-key resolution,
-- SCD date matching, measures and inventory transformations remain
-- consistent across initial and subsequent loads.

CREATE OR REPLACE PROCEDURE PR_INCREMENTAL_ETL
AS
BEGIN
    DBMS_OUTPUT.PUT_LINE('INCREMENTAL ETL STARTED');

    PR_INCREMENTAL_CUSTOMER;
    PR_INCREMENTAL_STAFF;
    PR_INCREMENTAL_PRODUCT;
    PR_INCREMENTAL_BRANCH;
    PR_INCREMENTAL_SUPPLIER;

    -- PR_LOAD_PROMOTION is also reused from the initial ETL so any
    -- new promotion receives the same standardization rules.
    PR_LOAD_PROMOTION;

    -- Reuse the original fact loaders. Their NOT EXISTS logic makes
    -- them incremental while keeping all initial transformation rules.
    PR_LOAD_SALES;
    PR_LOAD_PURCHASE;
    PR_LOAD_INVENTORY;
    PR_LOAD_RATING;
    PR_LOAD_RETURN;

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('INCREMENTAL ETL COMPLETED');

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
PROMPT INCREMENTAL PROCEDURES CREATED
PROMPT ============================================================
