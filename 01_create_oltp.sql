SET DEFINE OFF
SET SQLBLANKLINES ON
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
WHENEVER SQLERROR CONTINUE NONE


PROMPT
PROMPT ============================================================
PROMPT RESET OLTP: DROP EXISTING TARGET TABLES
PROMPT ============================================================

DECLARE
    TYPE t_name_list IS TABLE OF VARCHAR2(30);
    l_tables t_name_list := t_name_list(
        'RETURN_ITEMS',
        'RETURN_REQUESTS',
        'ORDER_ITEM_RATINGS',
        'PURCHASE_ORDER_ITEMS',
        'PURCHASE_ORDERS',
        'ORDER_ITEMS',
        'ORDERS',
        'PROMOTION_PRODUCTS',
        'INVENTORY_MOVEMENTS',
        'BRANCH_PRODUCTS',
        'PRODUCT_PRICE_HISTORY',
        'PROMOTIONS',
        'PRODUCTS',
        'PRODUCT_CATEGORIES',
        'STAFFS',
        'SUPPLIERS',
        'CUSTOMERS',
        'BRANCHES'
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
PROMPT CREATE FRESHMART OLTP TABLES
PROMPT ============================================================

-- ============================================================
-- A. CUSTOMER
-- ============================================================

CREATE TABLE CUSTOMERS (
    CustomerID              VARCHAR2(20)    NOT NULL,
    CustomerName            VARCHAR2(120)   NOT NULL,
    Gender                  VARCHAR2(10)    NOT NULL,
    DateOfBirth             DATE            NOT NULL,
    RegisteredDate          DATE            NOT NULL,
    MembershipTier          VARCHAR2(20)    DEFAULT 'NON_MEMBER' NOT NULL,
    MembershipJoinDate      DATE,
    CONSTRAINT PK_CUSTOMERS PRIMARY KEY (CustomerID),
    CONSTRAINT CK_CUST_GENDER CHECK (Gender IN ('MALE','FEMALE','OTHER')),
    CONSTRAINT CK_CUST_TIER CHECK (MembershipTier IN ('NON_MEMBER','SILVER','GOLD','PLATINUM')),
    CONSTRAINT CK_CUST_JOIN_DATE CHECK (MembershipJoinDate IS NULL OR MembershipJoinDate >= RegisteredDate),
    CONSTRAINT CK_CUST_MEMBER_JOIN CHECK ((MembershipTier = 'NON_MEMBER' AND MembershipJoinDate IS NULL) OR (MembershipTier <> 'NON_MEMBER' AND MembershipJoinDate IS NOT NULL))
);

-- ============================================================
-- B. BRANCH AND STAFF
-- ============================================================

CREATE TABLE BRANCHES (
    BranchID                VARCHAR2(20)    NOT NULL,
    BranchName              VARCHAR2(120)   NOT NULL,
    City                    VARCHAR2(80)    NOT NULL,
    State                   VARCHAR2(80)    NOT NULL,
    OpeningDate             DATE            NOT NULL,
    ClosingDate             DATE,
    CONSTRAINT PK_BRANCHES PRIMARY KEY (BranchID),
    CONSTRAINT CK_BRANCH_DATES CHECK (ClosingDate IS NULL OR ClosingDate >= OpeningDate)
);

CREATE TABLE STAFFS (
    StaffID                 VARCHAR2(20)    NOT NULL,
    StaffName               VARCHAR2(120)   NOT NULL,
    StaffEmail              VARCHAR2(150)   NOT NULL,
    StaffPhoneNum           VARCHAR2(30)    NOT NULL,
    Role                    VARCHAR2(30)    NOT NULL,
    MonthlySalary           NUMBER(10,2)    NOT NULL,
    HireDate                DATE            NOT NULL,
    ResignedDate            DATE,
    BranchID                VARCHAR2(20)    NOT NULL,
    CONSTRAINT PK_STAFFS PRIMARY KEY (StaffID),
    CONSTRAINT UQ_STAFF_EMAIL UNIQUE (StaffEmail),
    CONSTRAINT FK_STAFF_BRANCH FOREIGN KEY (BranchID) REFERENCES BRANCHES (BranchID),
    CONSTRAINT CK_STAFF_ROLE CHECK (Role IN ('MANAGER','CASHIER','STOCK_STAFF','ADMIN')),
    CONSTRAINT CK_STAFF_SALARY CHECK ((Role = 'MANAGER' AND MonthlySalary >= 3000) OR (Role <> 'MANAGER' AND MonthlySalary >= 1700)),
    CONSTRAINT CK_STAFF_DATES CHECK (ResignedDate IS NULL OR ResignedDate >= HireDate)
);

-- ============================================================
-- C. PRODUCT AND INVENTORY
-- ============================================================

CREATE TABLE PRODUCT_CATEGORIES (
    CategoryID              VARCHAR2(20)    NOT NULL,
    CategoryName            VARCHAR2(100)   NOT NULL,
    CONSTRAINT PK_PRODUCT_CATEGORIES PRIMARY KEY (CategoryID),
    CONSTRAINT UQ_CATEGORY_NAME UNIQUE (CategoryName)
);

CREATE TABLE PRODUCTS (
    ProductID               VARCHAR2(20)    NOT NULL,
    ProductName             VARCHAR2(150)   NOT NULL,
    CategoryID              VARCHAR2(20)    NOT NULL,
    UnitMeasure             VARCHAR2(20)    NOT NULL,
    LaunchDate              DATE            NOT NULL,
    DiscontinuedDate        DATE,
    CONSTRAINT PK_PRODUCTS PRIMARY KEY (ProductID),
    CONSTRAINT FK_PRODUCT_CATEGORY FOREIGN KEY (CategoryID) REFERENCES PRODUCT_CATEGORIES (CategoryID),
    CONSTRAINT CK_PRODUCT_UNIT CHECK (UnitMeasure IN ('BAG','BOTTLE','BOX','CAN','TIN','PACK','PCS')),
    CONSTRAINT CK_PRODUCT_DATES CHECK (DiscontinuedDate IS NULL OR DiscontinuedDate >= LaunchDate)
);

CREATE TABLE PRODUCT_PRICE_HISTORY (
    PriceHistoryID          VARCHAR2(20)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    EffectiveFrom           DATE            NOT NULL,
    EffectiveTo             DATE,
    SellingPrice            NUMBER(12,2)    NOT NULL,
    UnitCost                NUMBER(12,2)    NOT NULL,
    CONSTRAINT PK_PRICE_HISTORY PRIMARY KEY (PriceHistoryID),
    CONSTRAINT FK_PRICE_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID),
    CONSTRAINT UQ_PRICE_VERSION UNIQUE (ProductID, EffectiveFrom),
    CONSTRAINT CK_PRICE_PERIOD CHECK (EffectiveTo IS NULL OR EffectiveTo >= EffectiveFrom),
    CONSTRAINT CK_PRICE_SELL_POS CHECK (SellingPrice > 0),
    CONSTRAINT CK_PRICE_COST_POS CHECK (UnitCost >= 0)
);

CREATE TABLE BRANCH_PRODUCTS (
    BranchID                VARCHAR2(20)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    QuantityOnHand          NUMBER(10)      DEFAULT 0 NOT NULL,
    ReorderLevel            NUMBER(10)      DEFAULT 0 NOT NULL,
    ReorderQuantity         NUMBER(10)      DEFAULT 0 NOT NULL,
    StockedFromDate         DATE            NOT NULL,
    StockedUntilDate        DATE,
    CONSTRAINT PK_BRANCH_PRODUCTS PRIMARY KEY (BranchID, ProductID),
    CONSTRAINT FK_BP_BRANCH FOREIGN KEY (BranchID) REFERENCES BRANCHES (BranchID),
    CONSTRAINT FK_BP_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID),
    CONSTRAINT CK_BP_QOH CHECK (QuantityOnHand >= 0),
    CONSTRAINT CK_BP_REORDER_LEVEL CHECK (ReorderLevel >= 0),
    CONSTRAINT CK_BP_REORDER_QTY CHECK (ReorderQuantity >= 0),
    CONSTRAINT CK_BP_DATES CHECK (StockedUntilDate IS NULL OR StockedUntilDate >= StockedFromDate)
);

CREATE TABLE INVENTORY_MOVEMENTS (
    InventoryMovementID     VARCHAR2(24)    NOT NULL,
    BranchID                VARCHAR2(20)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    MovementDateTime        TIMESTAMP       NOT NULL,
    MovementType            VARCHAR2(20)    NOT NULL,
    Quantity                NUMBER(10)      NOT NULL,
    CONSTRAINT PK_INVENTORY_MOVEMENTS PRIMARY KEY (InventoryMovementID),
    CONSTRAINT FK_IM_BRANCH FOREIGN KEY (BranchID) REFERENCES BRANCHES (BranchID),
    CONSTRAINT FK_IM_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID),
    CONSTRAINT CK_IM_TYPE CHECK (MovementType IN ('RECEIPT','SALE','RETURN_IN')),
    CONSTRAINT CK_IM_QTY CHECK (Quantity > 0)
);

-- ============================================================
-- D. PROMOTION
-- ============================================================

CREATE TABLE PROMOTIONS (
    PromotionID             VARCHAR2(20)    NOT NULL,
    PromotionName           VARCHAR2(150)   NOT NULL,
    PromotionType           VARCHAR2(30)    NOT NULL,
    DiscountValue           NUMBER(12,2)    DEFAULT 0 NOT NULL,
    StartDate               DATE            NOT NULL,
    EndDate                 DATE            NOT NULL,
    CampaignChannel         VARCHAR2(20)    NOT NULL,
    BudgetAmount            NUMBER(14,2)    DEFAULT 0 NOT NULL,
    CONSTRAINT PK_PROMOTIONS PRIMARY KEY (PromotionID),
    CONSTRAINT CK_PROMO_TYPE CHECK (PromotionType IN ('PERCENTAGE','FIXED_AMOUNT','BUNDLE','MEMBER_SPECIAL')),
    CONSTRAINT CK_PROMO_CHANNEL CHECK (CampaignChannel IN ('IN_STORE','ONLINE','ALL')),
    CONSTRAINT CK_PROMO_DATES CHECK (EndDate >= StartDate),
    CONSTRAINT CK_PROMO_DISCOUNT CHECK (DiscountValue >= 0),
    CONSTRAINT CK_PROMO_BUDGET CHECK (BudgetAmount >= 0)
);

CREATE TABLE PROMOTION_PRODUCTS (
    PromotionID             VARCHAR2(20)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    CONSTRAINT PK_PROMOTION_PRODUCTS PRIMARY KEY (PromotionID, ProductID),
    CONSTRAINT FK_PP_PROMO FOREIGN KEY (PromotionID) REFERENCES PROMOTIONS (PromotionID),
    CONSTRAINT FK_PP_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID)
);

-- ============================================================
-- E. SALES
-- ============================================================

CREATE TABLE ORDERS (
    OrderID                 VARCHAR2(24)    NOT NULL,
    OrderDateTime           TIMESTAMP       NOT NULL,
    CustomerID              VARCHAR2(20)    NOT NULL,
    BranchID                VARCHAR2(20)    NOT NULL,
    StaffID                 VARCHAR2(20),
    SalesChannel            VARCHAR2(20)    NOT NULL,
    FulfillmentType         VARCHAR2(20)    NOT NULL,
    OrderStatus             VARCHAR2(20)    NOT NULL,
    SubtotalAmount          NUMBER(14,2)    DEFAULT 0 NOT NULL,
    OrderDiscountAmount     NUMBER(14,2)    DEFAULT 0 NOT NULL,
    GrandTotal              NUMBER(14,2)    DEFAULT 0 NOT NULL,
    CONSTRAINT PK_ORDERS PRIMARY KEY (OrderID),
    CONSTRAINT FK_ORDER_CUSTOMER FOREIGN KEY (CustomerID) REFERENCES CUSTOMERS (CustomerID),
    CONSTRAINT FK_ORDER_BRANCH FOREIGN KEY (BranchID) REFERENCES BRANCHES (BranchID),
    CONSTRAINT FK_ORDER_STAFF FOREIGN KEY (StaffID) REFERENCES STAFFS (StaffID),
    CONSTRAINT CK_ORDER_CHANNEL CHECK (SalesChannel IN ('IN_STORE','WEB','MOBILE_APP')),
    CONSTRAINT CK_ORDER_FULFILL CHECK (FulfillmentType IN ('WALK_IN','PICKUP','DELIVERY')),
    CONSTRAINT CK_ORDER_STATUS CHECK (OrderStatus IN ('PENDING','PROCESSING','COMPLETED','CANCELLED')),
    CONSTRAINT CK_ORDER_SUBTOTAL CHECK (SubtotalAmount >= 0),
    CONSTRAINT CK_ORDER_DISCOUNT CHECK (OrderDiscountAmount >= 0 AND OrderDiscountAmount <= SubtotalAmount),
    CONSTRAINT CK_ORDER_TOTAL CHECK (GrandTotal >= 0 AND GrandTotal <= SubtotalAmount)
);

CREATE TABLE ORDER_ITEMS (
    OrderItemID             VARCHAR2(24)    NOT NULL,
    OrderID                 VARCHAR2(24)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    PromotionID             VARCHAR2(20),
    Quantity                NUMBER(10)      NOT NULL,
    UnitSellingPrice        NUMBER(12,2)    NOT NULL,
    UnitCost                NUMBER(12,2)    NOT NULL,
    DiscountAmount          NUMBER(14,2)    DEFAULT 0 NOT NULL,
    GrossAmount             NUMBER(14,2)    NOT NULL,
    NetAmount               NUMBER(14,2)    NOT NULL,
    CONSTRAINT PK_ORDER_ITEMS PRIMARY KEY (OrderItemID),
    CONSTRAINT FK_OI_ORDER FOREIGN KEY (OrderID) REFERENCES ORDERS (OrderID),
    CONSTRAINT FK_OI_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID),
    CONSTRAINT FK_OI_PROMOTION FOREIGN KEY (PromotionID) REFERENCES PROMOTIONS (PromotionID),
    CONSTRAINT CK_OI_QTY CHECK (Quantity > 0),
    CONSTRAINT CK_OI_SELL_PRICE CHECK (UnitSellingPrice > 0),
    CONSTRAINT CK_OI_UNIT_COST CHECK (UnitCost >= 0),
    CONSTRAINT CK_OI_DISCOUNT CHECK (DiscountAmount >= 0),
    CONSTRAINT CK_OI_GROSS CHECK (GrossAmount = ROUND(Quantity * UnitSellingPrice, 2)),
    CONSTRAINT CK_OI_NET CHECK (NetAmount = ROUND(GrossAmount - DiscountAmount, 2) AND NetAmount >= 0)
);

-- ============================================================
-- F. SUPPLIER AND PROCUREMENT
-- ============================================================

CREATE TABLE SUPPLIERS (
    SupplierID              VARCHAR2(20)    NOT NULL,
    SupplierName            VARCHAR2(150)   NOT NULL,
    SupplierEmail           VARCHAR2(150)   NOT NULL,
    SupplierPhoneNum        VARCHAR2(30)    NOT NULL,
    City                    VARCHAR2(80)    NOT NULL,
    State                   VARCHAR2(80)    NOT NULL,
    CONSTRAINT PK_SUPPLIERS PRIMARY KEY (SupplierID)
);

CREATE TABLE PURCHASE_ORDERS (
    PurchaseOrderID         VARCHAR2(24)    NOT NULL,
    OrderDate               DATE            NOT NULL,
    ExpectedDeliveryDate    DATE            NOT NULL,
    ReceivedDate            DATE,
    Status                  VARCHAR2(20)    NOT NULL,
    SupplierID              VARCHAR2(20)    NOT NULL,
    BranchID                VARCHAR2(20)    NOT NULL,
    StaffID                 VARCHAR2(20)    NOT NULL,
    TotalAmount             NUMBER(14,2)    DEFAULT 0 NOT NULL,
    CONSTRAINT PK_PURCHASE_ORDERS PRIMARY KEY (PurchaseOrderID),
    CONSTRAINT FK_PO_SUPPLIER FOREIGN KEY (SupplierID) REFERENCES SUPPLIERS (SupplierID),
    CONSTRAINT FK_PO_BRANCH FOREIGN KEY (BranchID) REFERENCES BRANCHES (BranchID),
    CONSTRAINT FK_PO_STAFF FOREIGN KEY (StaffID) REFERENCES STAFFS (StaffID),
    CONSTRAINT CK_PO_STATUS CHECK (Status IN ('PENDING','APPROVED','PARTIAL','RECEIVED','CANCELLED')),
    CONSTRAINT CK_PO_EXPECTED_DATE CHECK (ExpectedDeliveryDate >= OrderDate),
    CONSTRAINT CK_PO_RECEIVED_DATE CHECK (ReceivedDate IS NULL OR ReceivedDate >= OrderDate),
    CONSTRAINT CK_PO_TOTAL CHECK (TotalAmount >= 0)
);

CREATE TABLE PURCHASE_ORDER_ITEMS (
    PurchaseOrderID         VARCHAR2(24)    NOT NULL,
    ProductID               VARCHAR2(20)    NOT NULL,
    QuantityOrdered         NUMBER(10)      NOT NULL,
    QuantityReceived        NUMBER(10)      DEFAULT 0 NOT NULL,
    UnitPurchaseCost        NUMBER(12,2)    NOT NULL,
    LineTotal               NUMBER(14,2)    NOT NULL,
    CONSTRAINT PK_PURCHASE_ORDER_ITEMS PRIMARY KEY (PurchaseOrderID, ProductID),
    CONSTRAINT FK_POI_ORDER FOREIGN KEY (PurchaseOrderID) REFERENCES PURCHASE_ORDERS (PurchaseOrderID),
    CONSTRAINT FK_POI_PRODUCT FOREIGN KEY (ProductID) REFERENCES PRODUCTS (ProductID),
    CONSTRAINT CK_POI_QTY_ORDERED CHECK (QuantityOrdered > 0),
    CONSTRAINT CK_POI_QTY_RECEIVED CHECK (QuantityReceived >= 0 AND QuantityReceived <= QuantityOrdered),
    CONSTRAINT CK_POI_COST CHECK (UnitPurchaseCost > 0),
    CONSTRAINT CK_POI_LINE_TOTAL CHECK (LineTotal = ROUND(QuantityOrdered * UnitPurchaseCost, 2))
);

-- ============================================================
-- G. PRODUCT RATING AND RETURNS
-- ============================================================

CREATE TABLE ORDER_ITEM_RATINGS (
    RatingID                VARCHAR2(24)    NOT NULL,
    OrderItemID             VARCHAR2(24)    NOT NULL,
    RatingDateTime          TIMESTAMP       NOT NULL,
    RatingScore             NUMBER(1)       NOT NULL,
    CONSTRAINT PK_ORDER_ITEM_RATINGS PRIMARY KEY (RatingID),
    CONSTRAINT UQ_RATING_ORDER_ITEM UNIQUE (OrderItemID),
    CONSTRAINT FK_RATING_ORDER_ITEM FOREIGN KEY (OrderItemID) REFERENCES ORDER_ITEMS (OrderItemID),
    CONSTRAINT CK_RATING_SCORE CHECK (RatingScore BETWEEN 1 AND 5)
);

CREATE TABLE RETURN_REQUESTS (
    ReturnID                VARCHAR2(24)    NOT NULL,
    OrderID                 VARCHAR2(24)    NOT NULL,
    RequestDate             DATE            NOT NULL,
    ProcessedDate           DATE,
    StaffID                 VARCHAR2(20),
    ResolutionType          VARCHAR2(20),
    CONSTRAINT PK_RETURN_REQUESTS PRIMARY KEY (ReturnID),
    CONSTRAINT FK_RETREQ_ORDER FOREIGN KEY (OrderID) REFERENCES ORDERS (OrderID),
    CONSTRAINT FK_RETREQ_STAFF FOREIGN KEY (StaffID) REFERENCES STAFFS (StaffID),
    CONSTRAINT CK_RETREQ_PROCESSED CHECK (ProcessedDate IS NULL OR ProcessedDate >= RequestDate),
    CONSTRAINT CK_RETREQ_RESOLUTION CHECK (ResolutionType IS NULL OR ResolutionType IN ('REFUND','REPLACEMENT','REJECTED')),
    CONSTRAINT CK_RETREQ_COMPLETE CHECK ((ProcessedDate IS NULL AND ResolutionType IS NULL) OR (ProcessedDate IS NOT NULL AND ResolutionType IS NOT NULL))
);

CREATE TABLE RETURN_ITEMS (
    ReturnItemID            VARCHAR2(24)    NOT NULL,
    ReturnID                VARCHAR2(24)    NOT NULL,
    OrderItemID             VARCHAR2(24)    NOT NULL,
    ReturnReason            VARCHAR2(30)    NOT NULL,
    QuantityReturned        NUMBER(10)      NOT NULL,
    RefundAmount            NUMBER(14,2)    DEFAULT 0 NOT NULL,
    CONSTRAINT PK_RETURN_ITEMS PRIMARY KEY (ReturnItemID),
    CONSTRAINT FK_RETITEM_REQUEST FOREIGN KEY (ReturnID) REFERENCES RETURN_REQUESTS (ReturnID),
    CONSTRAINT FK_RETITEM_ORDER_ITEM FOREIGN KEY (OrderItemID) REFERENCES ORDER_ITEMS (OrderItemID),
    CONSTRAINT CK_RETITEM_REASON CHECK (ReturnReason IN ('DAMAGED','EXPIRED','WRONG_ITEM','POOR_QUALITY','MISSING_PART','OTHER')),
    CONSTRAINT CK_RETITEM_QTY CHECK (QuantityReturned > 0),
    CONSTRAINT CK_RETITEM_REFUND CHECK (RefundAmount >= 0)
);

-- ============================================================
-- H. SUPPORTING INDEXES FOR ETL / OPERATIONAL LOOKUPS
-- Primary-key and unique-constraint indexes are created by Oracle.
-- These indexes target frequent non-PK lookup/join columns.
-- ============================================================

CREATE INDEX IX_ORDER_DATE ON ORDERS (OrderDateTime);
CREATE INDEX IX_ORDER_CUSTOMER ON ORDERS (CustomerID);
CREATE INDEX IX_ORDER_BRANCH_DATE ON ORDERS (BranchID, OrderDateTime);
CREATE INDEX IX_ORDER_ITEM_ORDER ON ORDER_ITEMS (OrderID);
CREATE INDEX IX_PRICE_PRODUCT_DATES ON PRODUCT_PRICE_HISTORY (ProductID, EffectiveFrom, EffectiveTo);
CREATE INDEX IX_INV_BRANCH_PRODUCT_DATE ON INVENTORY_MOVEMENTS (BranchID, ProductID, MovementDateTime);
CREATE INDEX IX_PO_ORDER_DATE ON PURCHASE_ORDERS (OrderDate);
CREATE INDEX IX_PO_SUPPLIER ON PURCHASE_ORDERS (SupplierID);
CREATE INDEX IX_RETURN_ORDER ON RETURN_REQUESTS (OrderID);
CREATE INDEX IX_RETURN_ITEM_ORDERITEM ON RETURN_ITEMS (OrderItemID);

PROMPT
PROMPT ============================================================
PROMPT FRESHMART OLTP TABLE CREATION STATUS
PROMPT ============================================================

COLUMN table_name FORMAT A30
COLUMN create_status FORMAT A18

WITH expected AS (
SELECT 1 AS seq_no, 'CUSTOMERS' AS table_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'BRANCHES' AS table_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'STAFFS' AS table_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'PRODUCT_CATEGORIES' AS table_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PRODUCT_PRICE_HISTORY' AS table_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'BRANCH_PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 8 AS seq_no, 'INVENTORY_MOVEMENTS' AS table_name FROM dual
UNION ALL
SELECT 9 AS seq_no, 'PROMOTIONS' AS table_name FROM dual
UNION ALL
SELECT 10 AS seq_no, 'PROMOTION_PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 11 AS seq_no, 'ORDERS' AS table_name FROM dual
UNION ALL
SELECT 12 AS seq_no, 'ORDER_ITEMS' AS table_name FROM dual
UNION ALL
SELECT 13 AS seq_no, 'SUPPLIERS' AS table_name FROM dual
UNION ALL
SELECT 14 AS seq_no, 'PURCHASE_ORDERS' AS table_name FROM dual
UNION ALL
SELECT 15 AS seq_no, 'PURCHASE_ORDER_ITEMS' AS table_name FROM dual
UNION ALL
SELECT 16 AS seq_no, 'ORDER_ITEM_RATINGS' AS table_name FROM dual
UNION ALL
SELECT 17 AS seq_no, 'RETURN_REQUESTS' AS table_name FROM dual
UNION ALL
SELECT 18 AS seq_no, 'RETURN_ITEMS' AS table_name FROM dual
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
PROMPT --- FRESHMART OLTP TABLE SUMMARY ---

WITH expected AS (
SELECT 1 AS seq_no, 'CUSTOMERS' AS table_name FROM dual
UNION ALL
SELECT 2 AS seq_no, 'BRANCHES' AS table_name FROM dual
UNION ALL
SELECT 3 AS seq_no, 'STAFFS' AS table_name FROM dual
UNION ALL
SELECT 4 AS seq_no, 'PRODUCT_CATEGORIES' AS table_name FROM dual
UNION ALL
SELECT 5 AS seq_no, 'PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 6 AS seq_no, 'PRODUCT_PRICE_HISTORY' AS table_name FROM dual
UNION ALL
SELECT 7 AS seq_no, 'BRANCH_PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 8 AS seq_no, 'INVENTORY_MOVEMENTS' AS table_name FROM dual
UNION ALL
SELECT 9 AS seq_no, 'PROMOTIONS' AS table_name FROM dual
UNION ALL
SELECT 10 AS seq_no, 'PROMOTION_PRODUCTS' AS table_name FROM dual
UNION ALL
SELECT 11 AS seq_no, 'ORDERS' AS table_name FROM dual
UNION ALL
SELECT 12 AS seq_no, 'ORDER_ITEMS' AS table_name FROM dual
UNION ALL
SELECT 13 AS seq_no, 'SUPPLIERS' AS table_name FROM dual
UNION ALL
SELECT 14 AS seq_no, 'PURCHASE_ORDERS' AS table_name FROM dual
UNION ALL
SELECT 15 AS seq_no, 'PURCHASE_ORDER_ITEMS' AS table_name FROM dual
UNION ALL
SELECT 16 AS seq_no, 'ORDER_ITEM_RATINGS' AS table_name FROM dual
UNION ALL
SELECT 17 AS seq_no, 'RETURN_REQUESTS' AS table_name FROM dual
UNION ALL
SELECT 18 AS seq_no, 'RETURN_ITEMS' AS table_name FROM dual
)
SELECT COUNT(*) AS expected_tables,
       COUNT(t.table_name) AS successful_tables,
       COUNT(*) - COUNT(t.table_name) AS failed_tables
FROM expected e
LEFT JOIN user_tables t
       ON t.table_name = e.table_name;

PROMPT
PROMPT ============================================================
PROMPT END FRESHMART OLTP REBUILD
PROMPT If FAILED_TABLES = 0, all 18 OLTP tables were created.
PROMPT ============================================================