SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
WHENEVER SQLERROR CONTINUE NONE


PROMPT
PROMPT ============================================================
PROMPT RESET OLAP: DROP EXISTING TARGET TABLES
PROMPT ============================================================

DECLARE
    TYPE t_name_list IS TABLE OF VARCHAR2(30);
    l_tables t_name_list := t_name_list(
        'RETURN_FACT',
        'PRODUCT_RATING_FACT',
        'PURCHASE_FACT',
        'INVENTORY_FACT',
        'SALES_FACT',
        'SUPPLIER_DIM',
        'PROMOTION_DIM',
        'PRODUCT_DIM',
        'STAFF_DIM',
        'CUSTOMER_DIM',
        'BRANCH_DIM',
        'DATE_DIM'
    );
BEGIN
    FOR i IN 1 .. l_tables.COUNT LOOP
        BEGIN
            EXECUTE IMMEDIATE
                'DROP TABLE ' || l_tables(i) || ' CASCADE CONSTRAINTS PURGE';
            DBMS_OUTPUT.PUT_LINE('[DROPPED]   ' || l_tables(i));
        EXCEPTION
            WHEN OTHERS THEN
                IF SQLCODE = -942 THEN
                    DBMS_OUTPUT.PUT_LINE('[NOT FOUND] ' || l_tables(i));
                ELSE
                    DBMS_OUTPUT.PUT_LINE('[DROP FAILED] ' || l_tables(i) ||
                                         ' -> ORA' || SQLCODE || ': ' || SQLERRM);
                    RAISE;
                END IF;
        END;
    END LOOP;
END;
/

PROMPT
PROMPT ============================================================
PROMPT RESET OLAP: DROP EXISTING SURROGATE-KEY SEQUENCES
PROMPT ============================================================

DECLARE
    TYPE t_name_list IS TABLE OF VARCHAR2(30);
    l_sequences t_name_list := t_name_list(
        'DATE_SEQ',
        'CUSTOMER_DIM_SEQ',
        'BRANCH_DIM_SEQ',
        'STAFF_DIM_SEQ',
        'PRODUCT_DIM_SEQ',
        'PROMOTION_DIM_SEQ',
        'SUPPLIER_DIM_SEQ'
    );
BEGIN
    FOR i IN 1 .. l_sequences.COUNT LOOP
        BEGIN
            EXECUTE IMMEDIATE 'DROP SEQUENCE ' || l_sequences(i);
            DBMS_OUTPUT.PUT_LINE('[DROPPED]   ' || l_sequences(i));
        EXCEPTION
            WHEN OTHERS THEN
                IF SQLCODE = -2289 THEN
                    DBMS_OUTPUT.PUT_LINE('[NOT FOUND] ' || l_sequences(i));
                ELSE
                    DBMS_OUTPUT.PUT_LINE('[DROP FAILED] ' || l_sequences(i) ||
                                         ' -> ORA' || SQLCODE || ': ' || SQLERRM);
                    RAISE;
                END IF;
        END;
    END LOOP;
END;
/

PROMPT
PROMPT ============================================================
PROMPT CREATE FRESHMART OLAP SEQUENCES, DIMENSIONS AND FACTS
PROMPT ============================================================

-- ============================================================
-- DIMENSION SURROGATE-KEY SEQUENCES
-- ============================================================

CREATE SEQUENCE DATE_SEQ START WITH 100001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE CUSTOMER_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE BRANCH_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE STAFF_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE PRODUCT_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE PROMOTION_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;
CREATE SEQUENCE SUPPLIER_DIM_SEQ START WITH 1001 INCREMENT BY 1 NOCACHE NOCYCLE;

-- ============================================================
-- A. DIMENSIONS
-- ============================================================

CREATE TABLE DATE_DIM (
    date_key                NUMBER(10)      NOT NULL,
    cal_date                DATE            NOT NULL,
    full_desc               VARCHAR2(40)    NOT NULL,
    day_week                VARCHAR2(10)    NOT NULL,
    day_num_month           NUMBER(2)       NOT NULL,
    day_num_year            NUMBER(3)       NOT NULL,
    last_day_ind            CHAR(1)         NOT NULL,
    cal_week_end_date       DATE            NOT NULL,
    cal_week_year           VARCHAR2(12)    NOT NULL,
    month_name              VARCHAR2(12)    NOT NULL,
    cal_month_year          VARCHAR2(20)    NOT NULL,
    cal_year_month          VARCHAR2(7)     NOT NULL,
    cal_quarter             NUMBER(1)       NOT NULL,
    cal_year_quarter        VARCHAR2(10)    NOT NULL,
    cal_year                NUMBER(4)       NOT NULL,
    holiday_ind             CHAR(1)         DEFAULT 'N' NOT NULL,
    weekday_ind             CHAR(1)         NOT NULL,
    festive_event           VARCHAR2(60),
    CONSTRAINT PK_DATE_DIM PRIMARY KEY (date_key),
    CONSTRAINT UQ_DATE_DIM_DATE UNIQUE (cal_date),
    CONSTRAINT CK_DATE_LAST_DAY CHECK (last_day_ind IN ('Y','N')),
    CONSTRAINT CK_DATE_HOLIDAY CHECK (holiday_ind IN ('Y','N')),
    CONSTRAINT CK_DATE_WEEKDAY CHECK (weekday_ind IN ('Y','N')),
    CONSTRAINT CK_DATE_MONTH_DAY CHECK (day_num_month BETWEEN 1 AND 31),
    CONSTRAINT CK_DATE_YEAR_DAY CHECK (day_num_year BETWEEN 1 AND 366),
    CONSTRAINT CK_DATE_QUARTER CHECK (cal_quarter BETWEEN 1 AND 4)
);

-- CUSTOMER_DIM: Type 2 SCD. SCD trigger = MembershipTier change.
CREATE TABLE CUSTOMER_DIM (
    customer_key            NUMBER(10)      NOT NULL,
    customerID              VARCHAR2(20)    NOT NULL,
    customerName            VARCHAR2(120)   NOT NULL,
    gender                  VARCHAR2(10)    NOT NULL,
    dateOfBirth             DATE            NOT NULL,
    registeredDate          DATE            NOT NULL,
    membershipTier          VARCHAR2(20)    NOT NULL,
    membershipJoinDate      DATE,
    effective_start_date    DATE            NOT NULL,
    effective_end_date      DATE            DEFAULT DATE '9999-12-31' NOT NULL,
    is_current_flag         CHAR(1)         DEFAULT 'Y' NOT NULL,
    CONSTRAINT PK_CUSTOMER_DIM PRIMARY KEY (customer_key),
    CONSTRAINT UQ_CUST_DIM_VER UNIQUE (customerID, effective_start_date),
    CONSTRAINT CK_CD_GENDER CHECK (gender IN ('MALE','FEMALE','OTHER')),
    CONSTRAINT CK_CD_TIER CHECK (membershipTier IN ('NON_MEMBER','SILVER','GOLD','PLATINUM')),
    CONSTRAINT CK_CD_JOIN_DATE CHECK (membershipJoinDate IS NULL OR membershipJoinDate >= registeredDate),
    CONSTRAINT CK_CD_CURRENT CHECK (is_current_flag IN ('Y','N')),
    CONSTRAINT CK_CD_PERIOD CHECK (effective_end_date >= effective_start_date)
);

CREATE TABLE BRANCH_DIM (
    branch_key              NUMBER(10)      NOT NULL,
    branchID                VARCHAR2(20)    NOT NULL,
    branchName              VARCHAR2(120)   NOT NULL,
    city                    VARCHAR2(80)    NOT NULL,
    state                   VARCHAR2(80)    NOT NULL,
    openingDate             DATE            NOT NULL,
    closingDate             DATE,
    CONSTRAINT PK_BRANCH_DIM PRIMARY KEY (branch_key),
    CONSTRAINT UQ_BRANCH_DIM_BK UNIQUE (branchID),
    CONSTRAINT CK_BD_DATES CHECK (closingDate IS NULL OR closingDate >= openingDate)
);

-- STAFF_DIM: Type 2 SCD. SCD triggers = Role or BranchID change.
CREATE TABLE STAFF_DIM (
    staff_key               NUMBER(10)      NOT NULL,
    staffID                 VARCHAR2(20)    NOT NULL,
    staffName               VARCHAR2(120)   NOT NULL,
    staffEmail              VARCHAR2(150)   NOT NULL,
    staffPhoneNum           VARCHAR2(30)    NOT NULL,
    role                    VARCHAR2(30)    NOT NULL,
    monthlySalary           NUMBER(10,2)    NOT NULL,
    hireDate                DATE            NOT NULL,
    resignedDate            DATE,
    branchID                VARCHAR2(20)    NOT NULL,
    effective_start_date    DATE            NOT NULL,
    effective_end_date      DATE            DEFAULT DATE '9999-12-31' NOT NULL,
    is_current_flag         CHAR(1)         DEFAULT 'Y' NOT NULL,
    CONSTRAINT PK_STAFF_DIM PRIMARY KEY (staff_key),
    CONSTRAINT UQ_STAFF_DIM_VER UNIQUE (staffID, effective_start_date),
    CONSTRAINT CK_SD_ROLE CHECK (role IN ('MANAGER','CASHIER','STOCK_STAFF','ADMIN','UNKNOWN')),
    CONSTRAINT CK_SD_SALARY CHECK ((staffID = 'UNKNOWN' AND monthlySalary = 0) OR (staffID <> 'UNKNOWN' AND ((role = 'MANAGER' AND monthlySalary >= 3000) OR (role <> 'MANAGER' AND monthlySalary >= 1700)))),
    CONSTRAINT CK_SD_DATES CHECK (resignedDate IS NULL OR resignedDate >= hireDate),
    CONSTRAINT CK_SD_CURRENT CHECK (is_current_flag IN ('Y','N')),
    CONSTRAINT CK_SD_PERIOD CHECK (effective_end_date >= effective_start_date)
);

-- PRODUCT_DIM: Type 2 SCD. SCD triggers = standard price or cost change.
CREATE TABLE PRODUCT_DIM (
    product_key             NUMBER(10)      NOT NULL,
    productID               VARCHAR2(20)    NOT NULL,
    productName             VARCHAR2(150)   NOT NULL,
    categoryID              VARCHAR2(20)    NOT NULL,
    categoryName            VARCHAR2(100)   NOT NULL,
    unitMeasure             VARCHAR2(20)    NOT NULL,
    launchDate              DATE            NOT NULL,
    discontinuedDate        DATE,
    standardSellingPrice    NUMBER(12,2)    NOT NULL,
    standardUnitCost        NUMBER(12,2)    NOT NULL,
    effective_start_date    DATE            NOT NULL,
    effective_end_date      DATE            DEFAULT DATE '9999-12-31' NOT NULL,
    is_current_flag         CHAR(1)         DEFAULT 'Y' NOT NULL,
    CONSTRAINT PK_PRODUCT_DIM PRIMARY KEY (product_key),
    CONSTRAINT UQ_PROD_DIM_VER UNIQUE (productID, effective_start_date),
    CONSTRAINT CK_PD_UNIT CHECK (unitMeasure IN ('BAG','BOTTLE','BOX','CAN','TIN','PACK','PCS')),
    CONSTRAINT CK_PD_DATES CHECK (discontinuedDate IS NULL OR discontinuedDate >= launchDate),
    CONSTRAINT CK_PD_SELL_PRICE CHECK (standardSellingPrice > 0),
    CONSTRAINT CK_PD_UNIT_COST CHECK (standardUnitCost >= 0),
    CONSTRAINT CK_PD_CURRENT CHECK (is_current_flag IN ('Y','N')),
    CONSTRAINT CK_PD_PERIOD CHECK (effective_end_date >= effective_start_date)
);

CREATE TABLE PROMOTION_DIM (
    promotion_key           NUMBER(10)      NOT NULL,
    promotionID             VARCHAR2(20)    NOT NULL,
    promotionName           VARCHAR2(150)   NOT NULL,
    promotionType           VARCHAR2(30)    NOT NULL,
    discountValue           NUMBER(12,2)    DEFAULT 0 NOT NULL,
    startDate               DATE            NOT NULL,
    endDate                 DATE            NOT NULL,
    campaignChannel         VARCHAR2(20)    NOT NULL,
    budgetAmount            NUMBER(14,2)    DEFAULT 0 NOT NULL,
    CONSTRAINT PK_PROMOTION_DIM PRIMARY KEY (promotion_key),
    CONSTRAINT UQ_PROMO_DIM_BK UNIQUE (promotionID),
    CONSTRAINT CK_PMD_TYPE CHECK (promotionType IN ('PERCENTAGE','FIXED_AMOUNT','BUNDLE','MEMBER_SPECIAL')),
    CONSTRAINT CK_PMD_CHANNEL CHECK (campaignChannel IN ('IN_STORE','ONLINE','ALL')),
    CONSTRAINT CK_PMD_DATES CHECK (endDate >= startDate),
    CONSTRAINT CK_PMD_DISCOUNT CHECK (discountValue >= 0),
    CONSTRAINT CK_PMD_BUDGET CHECK (budgetAmount >= 0)
);

CREATE TABLE SUPPLIER_DIM (
    supplier_key            NUMBER(10)      NOT NULL,
    supplierID              VARCHAR2(20)    NOT NULL,
    supplierName            VARCHAR2(150)   NOT NULL,
    supplierEmail           VARCHAR2(150)   NOT NULL,
    supplierPhoneNum        VARCHAR2(30)    NOT NULL,
    city                    VARCHAR2(80)    NOT NULL,
    state                   VARCHAR2(80)    NOT NULL,
    CONSTRAINT PK_SUPPLIER_DIM PRIMARY KEY (supplier_key),
    CONSTRAINT UQ_SUPPLIER_DIM_BK UNIQUE (supplierID)
);

-- ============================================================
-- B. FACT TABLES
-- ============================================================

-- SALES_FACT grain: one ORDER_ITEM from one COMPLETED order.
CREATE TABLE SALES_FACT (
    date_key                NUMBER(10)      NOT NULL,
    customer_key            NUMBER(10)      NOT NULL,
    product_key             NUMBER(10)      NOT NULL,
    branch_key              NUMBER(10)      NOT NULL,
    staff_key               NUMBER(10)      NOT NULL,
    promotion_key           NUMBER(10)      NOT NULL,
    orderItemID             VARCHAR2(24)    NOT NULL,
    orderID                 VARCHAR2(24)    NOT NULL,
    salesChannel            VARCHAR2(20)    NOT NULL,
    fulfillmentType         VARCHAR2(20)    NOT NULL,
    quantitySold            NUMBER(10)      NOT NULL,
    unitSellingPrice        NUMBER(12,2)    NOT NULL,
    unitCost                NUMBER(12,2)    NOT NULL,
    grossSalesAmount        NUMBER(14,2)    NOT NULL,
    discountAmount          NUMBER(14,2)    DEFAULT 0 NOT NULL,
    netSalesAmount          NUMBER(14,2)    NOT NULL,
    costAmount              NUMBER(14,2)    NOT NULL,
    grossProfitAmount       NUMBER(14,2)    NOT NULL,
    CONSTRAINT PK_SALES_FACT PRIMARY KEY (date_key, customer_key, product_key, branch_key, staff_key, promotion_key, orderItemID),
    CONSTRAINT FK_SF_DATE FOREIGN KEY (date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_SF_CUSTOMER FOREIGN KEY (customer_key) REFERENCES CUSTOMER_DIM (customer_key),
    CONSTRAINT FK_SF_PRODUCT FOREIGN KEY (product_key) REFERENCES PRODUCT_DIM (product_key),
    CONSTRAINT FK_SF_BRANCH FOREIGN KEY (branch_key) REFERENCES BRANCH_DIM (branch_key),
    CONSTRAINT FK_SF_STAFF FOREIGN KEY (staff_key) REFERENCES STAFF_DIM (staff_key),
    CONSTRAINT FK_SF_PROMOTION FOREIGN KEY (promotion_key) REFERENCES PROMOTION_DIM (promotion_key),
    CONSTRAINT UQ_SF_ORDER_ITEM UNIQUE (orderItemID),
    CONSTRAINT CK_SF_CHANNEL CHECK (salesChannel IN ('IN_STORE','WEB','MOBILE_APP')),
    CONSTRAINT CK_SF_FULFILL CHECK (fulfillmentType IN ('WALK_IN','PICKUP','DELIVERY')),
    CONSTRAINT CK_SF_QTY CHECK (quantitySold > 0),
    CONSTRAINT CK_SF_SELL_PRICE CHECK (unitSellingPrice > 0),
    CONSTRAINT CK_SF_UNIT_COST CHECK (unitCost >= 0),
    CONSTRAINT CK_SF_GROSS_FORMULA CHECK (grossSalesAmount = ROUND(quantitySold * unitSellingPrice, 2)),
    CONSTRAINT CK_SF_DISCOUNT CHECK (discountAmount >= 0 AND discountAmount <= grossSalesAmount),
    CONSTRAINT CK_SF_NET_FORMULA CHECK (netSalesAmount = ROUND(grossSalesAmount - discountAmount, 2) AND netSalesAmount >= 0),
    CONSTRAINT CK_SF_COST_FORMULA CHECK (costAmount = ROUND(quantitySold * unitCost, 2) AND costAmount >= 0),
    CONSTRAINT CK_SF_PROFIT_FORMULA CHECK (grossProfitAmount = ROUND(netSalesAmount - costAmount, 2))
);

-- INVENTORY_FACT grain: one Product x Branch x Date.
CREATE TABLE INVENTORY_FACT (
    date_key                NUMBER(10)      NOT NULL,
    branch_key              NUMBER(10)      NOT NULL,
    product_key             NUMBER(10)      NOT NULL,
    openingQuantity         NUMBER(12)      NOT NULL,
    receivedQuantity        NUMBER(12)      DEFAULT 0 NOT NULL,
    soldQuantity            NUMBER(12)      DEFAULT 0 NOT NULL,
    returnInQuantity        NUMBER(12)      DEFAULT 0 NOT NULL,
    closingQuantity         NUMBER(12)      NOT NULL,
    reorderLevel            NUMBER(12)      DEFAULT 0 NOT NULL,
    reorderQuantity         NUMBER(12)      DEFAULT 0 NOT NULL,
    CONSTRAINT PK_INVENTORY_FACT PRIMARY KEY (date_key, branch_key, product_key),
    CONSTRAINT FK_IF_DATE FOREIGN KEY (date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_IF_BRANCH FOREIGN KEY (branch_key) REFERENCES BRANCH_DIM (branch_key),
    CONSTRAINT FK_IF_PRODUCT FOREIGN KEY (product_key) REFERENCES PRODUCT_DIM (product_key),
    CONSTRAINT CK_IF_OPENING CHECK (openingQuantity >= 0),
    CONSTRAINT CK_IF_RECEIVED CHECK (receivedQuantity >= 0),
    CONSTRAINT CK_IF_SOLD CHECK (soldQuantity >= 0),
    CONSTRAINT CK_IF_RETURN_IN CHECK (returnInQuantity >= 0),
    CONSTRAINT CK_IF_CLOSING CHECK (closingQuantity >= 0),
    CONSTRAINT CK_IF_REORDER_LEVEL CHECK (reorderLevel >= 0),
    CONSTRAINT CK_IF_REORDER_QTY CHECK (reorderQuantity >= 0),
    CONSTRAINT CK_IF_BALANCE CHECK (closingQuantity = openingQuantity + receivedQuantity + returnInQuantity - soldQuantity)
);

-- PURCHASE_FACT grain: one PURCHASE_ORDER_ITEMS row.
-- received_date_key is nullable because an order may not yet be received.
CREATE TABLE PURCHASE_FACT (
    order_date_key          NUMBER(10)      NOT NULL,
    received_date_key       NUMBER(10),
    supplier_key            NUMBER(10)      NOT NULL,
    product_key             NUMBER(10)      NOT NULL,
    branch_key              NUMBER(10)      NOT NULL,
    staff_key               NUMBER(10)      NOT NULL,
    purchaseOrderID         VARCHAR2(24)    NOT NULL,
    purchaseStatus          VARCHAR2(20)    NOT NULL,
    quantityOrdered         NUMBER(10)      NOT NULL,
    quantityReceived        NUMBER(10)      DEFAULT 0 NOT NULL,
    unitPurchaseCost        NUMBER(12,2)    NOT NULL,
    purchaseLineAmount      NUMBER(14,2)    NOT NULL,
    leadTimeDays            NUMBER(6),
    CONSTRAINT PK_PURCHASE_FACT PRIMARY KEY (order_date_key, supplier_key, product_key, branch_key, staff_key, purchaseOrderID),
    CONSTRAINT FK_PF_ORDER_DATE FOREIGN KEY (order_date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_PF_RECEIVED_DATE FOREIGN KEY (received_date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_PF_SUPPLIER FOREIGN KEY (supplier_key) REFERENCES SUPPLIER_DIM (supplier_key),
    CONSTRAINT FK_PF_PRODUCT FOREIGN KEY (product_key) REFERENCES PRODUCT_DIM (product_key),
    CONSTRAINT FK_PF_BRANCH FOREIGN KEY (branch_key) REFERENCES BRANCH_DIM (branch_key),
    CONSTRAINT FK_PF_STAFF FOREIGN KEY (staff_key) REFERENCES STAFF_DIM (staff_key),
    CONSTRAINT UQ_PF_SOURCE_LINE UNIQUE (purchaseOrderID, product_key),
    CONSTRAINT CK_PF_STATUS CHECK (purchaseStatus IN ('PENDING','APPROVED','PARTIAL','RECEIVED','CANCELLED')),
    CONSTRAINT CK_PF_QTY_ORDERED CHECK (quantityOrdered > 0),
    CONSTRAINT CK_PF_QTY_RECEIVED CHECK (quantityReceived >= 0 AND quantityReceived <= quantityOrdered),
    CONSTRAINT CK_PF_UNIT_COST CHECK (unitPurchaseCost > 0),
    CONSTRAINT CK_PF_LINE_FORMULA CHECK (purchaseLineAmount = ROUND(quantityOrdered * unitPurchaseCost, 2)),
    CONSTRAINT CK_PF_LEAD_TIME CHECK (leadTimeDays IS NULL OR leadTimeDays >= 0)
);

-- PRODUCT_RATING_FACT grain: one ORDER_ITEM_RATINGS row.
CREATE TABLE PRODUCT_RATING_FACT (
    rating_date_key         NUMBER(10)      NOT NULL,
    customer_key            NUMBER(10)      NOT NULL,
    product_key             NUMBER(10)      NOT NULL,
    branch_key              NUMBER(10)      NOT NULL,
    ratingID                VARCHAR2(24)    NOT NULL,
    orderID                 VARCHAR2(24)    NOT NULL,
    orderItemID             VARCHAR2(24)    NOT NULL,
    ratingScore             NUMBER(1)       NOT NULL,
    CONSTRAINT PK_PRODUCT_RATING_FACT PRIMARY KEY (rating_date_key, customer_key, product_key, branch_key, ratingID),
    CONSTRAINT FK_PRF_DATE FOREIGN KEY (rating_date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_PRF_CUSTOMER FOREIGN KEY (customer_key) REFERENCES CUSTOMER_DIM (customer_key),
    CONSTRAINT FK_PRF_PRODUCT FOREIGN KEY (product_key) REFERENCES PRODUCT_DIM (product_key),
    CONSTRAINT FK_PRF_BRANCH FOREIGN KEY (branch_key) REFERENCES BRANCH_DIM (branch_key),
    CONSTRAINT UQ_PRF_RATING_ID UNIQUE (ratingID),
    CONSTRAINT UQ_PRF_ORDER_ITEM UNIQUE (orderItemID),
    CONSTRAINT CK_PRF_SCORE CHECK (ratingScore BETWEEN 1 AND 5)
);

-- RETURN_FACT grain: one RETURN_ITEMS row.
-- processed_date_key is nullable for an unprocessed return request.
CREATE TABLE RETURN_FACT (
    request_date_key        NUMBER(10)      NOT NULL,
    processed_date_key      NUMBER(10),
    customer_key            NUMBER(10)      NOT NULL,
    product_key             NUMBER(10)      NOT NULL,
    branch_key              NUMBER(10)      NOT NULL,
    staff_key               NUMBER(10)      NOT NULL,
    returnItemID            VARCHAR2(24)    NOT NULL,
    returnID                VARCHAR2(24)    NOT NULL,
    orderID                 VARCHAR2(24)    NOT NULL,
    orderItemID             VARCHAR2(24)    NOT NULL,
    returnReason            VARCHAR2(30)    NOT NULL,
    resolutionType          VARCHAR2(20),
    quantityReturned        NUMBER(10)      NOT NULL,
    refundAmount            NUMBER(14,2)    DEFAULT 0 NOT NULL,
    daysFromSaleToReturn    NUMBER(6)       NOT NULL,
    CONSTRAINT PK_RETURN_FACT PRIMARY KEY (request_date_key, customer_key, product_key, branch_key, staff_key, returnItemID),
    CONSTRAINT FK_RF_REQUEST_DATE FOREIGN KEY (request_date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_RF_PROCESSED_DATE FOREIGN KEY (processed_date_key) REFERENCES DATE_DIM (date_key),
    CONSTRAINT FK_RF_CUSTOMER FOREIGN KEY (customer_key) REFERENCES CUSTOMER_DIM (customer_key),
    CONSTRAINT FK_RF_PRODUCT FOREIGN KEY (product_key) REFERENCES PRODUCT_DIM (product_key),
    CONSTRAINT FK_RF_BRANCH FOREIGN KEY (branch_key) REFERENCES BRANCH_DIM (branch_key),
    CONSTRAINT FK_RF_STAFF FOREIGN KEY (staff_key) REFERENCES STAFF_DIM (staff_key),
    CONSTRAINT UQ_RF_RETURN_ITEM UNIQUE (returnItemID),
    CONSTRAINT CK_RF_REASON CHECK (returnReason IN ('DAMAGED','EXPIRED','WRONG_ITEM','POOR_QUALITY','MISSING_PART','OTHER')),
    CONSTRAINT CK_RF_RESOLUTION CHECK (resolutionType IS NULL OR resolutionType IN ('REFUND','REPLACEMENT','REJECTED')),
    CONSTRAINT CK_RF_QTY CHECK (quantityReturned > 0),
    CONSTRAINT CK_RF_REFUND CHECK (refundAmount >= 0),
    CONSTRAINT CK_RF_REJECT_REFUND CHECK (resolutionType <> 'REJECTED' OR refundAmount = 0),
    CONSTRAINT CK_RF_DAYS CHECK (daysFromSaleToReturn >= 0)
);

-- ============================================================
-- C. SUPPORTING INDEXES FOR SCD LOOKUPS, ETL AND REPORTING
-- Avoid duplicate indexes on columns already protected by UNIQUE.
-- ============================================================

CREATE INDEX IX_CD_CURRENT ON CUSTOMER_DIM (customerID, is_current_flag);
CREATE INDEX IX_SD_CURRENT ON STAFF_DIM (staffID, is_current_flag);
CREATE INDEX IX_PD_CURRENT ON PRODUCT_DIM (productID, is_current_flag);
CREATE INDEX IX_SF_ORDER ON SALES_FACT (orderID);
CREATE INDEX IX_PF_ORDER ON PURCHASE_FACT (purchaseOrderID);
CREATE INDEX IX_PRF_ORDER ON PRODUCT_RATING_FACT (orderID);
CREATE INDEX IX_RF_RETURN ON RETURN_FACT (returnID);
CREATE INDEX IX_RF_ORDER ON RETURN_FACT (orderID);
CREATE INDEX IX_RF_ORDER_ITEM ON RETURN_FACT (orderItemID);

-- ============================================================
-- D. ETL SPECIAL-ROW REMINDERS
-- ============================================================
-- Load these rows before fact loading:
--   STAFF_DIM:     staff_key = 0, staffID = 'UNKNOWN'
--   PROMOTION_DIM: promotion_key = 0, promotionID = 'NO_PROMO'
-- NULL source StaffID / PromotionID values map to these special keys,
-- because the corresponding fact composite-PK columns are NOT NULL.

PROMPT
PROMPT ============================================================
PROMPT FRESHMART OLAP TABLE CREATION STATUS
PROMPT ============================================================

COLUMN table_name FORMAT A30
COLUMN create_status FORMAT A18

WITH expected AS (
SELECT 1 AS seq_no, 'DATE_DIM' AS table_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'CUSTOMER_DIM' AS table_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'BRANCH_DIM' AS table_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'STAFF_DIM' AS table_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCT_DIM' AS table_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PROMOTION_DIM' AS table_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'SUPPLIER_DIM' AS table_name FROM dual
UNION ALL
SELECT 8 AS seq_no, 'SALES_FACT' AS table_name FROM dual
UNION ALL
SELECT 9 AS seq_no, 'INVENTORY_FACT' AS table_name FROM dual
UNION ALL
SELECT 10 AS seq_no, 'PURCHASE_FACT' AS table_name FROM dual
UNION ALL
SELECT 11 AS seq_no, 'PRODUCT_RATING_FACT' AS table_name FROM dual
UNION ALL
SELECT 12 AS seq_no, 'RETURN_FACT' AS table_name FROM dual
)
SELECT e.table_name,
       CASE
           WHEN t.table_name IS NOT NULL THEN 'SUCCESS'
           ELSE 'FAILED / MISSING'
       END AS create_status
FROM expected e
LEFT JOIN user_tables t
       ON t.table_name = e.table_name
ORDER BY e.seq_no;

PROMPT
PROMPT --- FRESHMART OLAP TABLE SUMMARY ---

WITH expected AS (
SELECT 1 AS seq_no, 'DATE_DIM' AS table_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'CUSTOMER_DIM' AS table_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'BRANCH_DIM' AS table_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'STAFF_DIM' AS table_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCT_DIM' AS table_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PROMOTION_DIM' AS table_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'SUPPLIER_DIM' AS table_name FROM dual
UNION ALL
SELECT 8 AS seq_no, 'SALES_FACT' AS table_name FROM dual
UNION ALL
SELECT 9 AS seq_no, 'INVENTORY_FACT' AS table_name FROM dual
UNION ALL
SELECT 10 AS seq_no, 'PURCHASE_FACT' AS table_name FROM dual
UNION ALL
SELECT 11 AS seq_no, 'PRODUCT_RATING_FACT' AS table_name FROM dual
UNION ALL
SELECT 12 AS seq_no, 'RETURN_FACT' AS table_name FROM dual
)
SELECT COUNT(*) AS expected_tables,
       COUNT(t.table_name) AS successful_tables,
       COUNT(*) - COUNT(t.table_name) AS failed_tables
FROM expected e
LEFT JOIN user_tables t
       ON t.table_name = e.table_name;

PROMPT
PROMPT ============================================================
PROMPT OLAP SEQUENCE CREATION STATUS
PROMPT ============================================================

COLUMN sequence_name FORMAT A30
COLUMN create_status FORMAT A18

WITH expected AS (
SELECT 1 AS seq_no, 'DATE_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'CUSTOMER_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'BRANCH_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'STAFF_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCT_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PROMOTION_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'SUPPLIER_DIM_SEQ' AS sequence_name FROM dual
)
SELECT e.sequence_name,
       CASE
           WHEN s.sequence_name IS NOT NULL THEN 'SUCCESS'
           ELSE 'FAILED / MISSING'
       END AS create_status
FROM expected e
LEFT JOIN user_sequences s
       ON s.sequence_name = e.sequence_name
ORDER BY e.seq_no;

PROMPT
PROMPT --- OLAP SEQUENCE SUMMARY ---

WITH expected AS (
SELECT 1 AS seq_no, 'DATE_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'CUSTOMER_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'BRANCH_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'STAFF_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCT_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PROMOTION_DIM_SEQ' AS sequence_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'SUPPLIER_DIM_SEQ' AS sequence_name FROM dual
)
SELECT COUNT(*) AS expected_sequences,
       COUNT(s.sequence_name) AS successful_sequences,
       COUNT(*) - COUNT(s.sequence_name) AS failed_sequences
FROM expected e
LEFT JOIN user_sequences s
       ON s.sequence_name = e.sequence_name;

PROMPT
PROMPT ============================================================
PROMPT END CREATE OLAP 
PROMPT If FAILED_TABLES = 0, all 12 OLAP tables were created.
PROMPT If FAILED_SEQUENCES = 0, all 7 OLAP sequences were created.
PROMPT ============================================================