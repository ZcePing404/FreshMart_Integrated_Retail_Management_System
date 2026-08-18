SET DEFINE OFF
SET SQLBLANKLINES ON
SET FEEDBACK ON
SET PAGESIZE 100
SET LINESIZE 220

PROMPT
PROMPT ============================================================
PROMPT FRESHMART ETL SOURCE VIEWS
PROMPT ============================================================
PROMPT These views simplify the OLTP source for the OLAP ETL.
PROMPT DATE_DIM is generated separately, so there is no VW_DATE.
PROMPT ============================================================


-- ============================================================
-- 1. CUSTOMER
-- Source: CUSTOMERS
-- Target: CUSTOMER_DIM
-- ============================================================

CREATE OR REPLACE VIEW VW_CUSTOMER AS
SELECT
    CustomerID,
    CustomerName,
    Gender,
    DateOfBirth,
    RegisteredDate,
    MembershipTier,
    MembershipJoinDate
FROM CUSTOMERS;


-- ============================================================
-- 2. BRANCH
-- Source: BRANCHES
-- Target: BRANCH_DIM
-- ============================================================

CREATE OR REPLACE VIEW VW_BRANCH AS
SELECT
    BranchID,
    BranchName,
    City,
    State,
    OpeningDate,
    ClosingDate
FROM BRANCHES;


-- ============================================================
-- 3. STAFF
-- Source: STAFFS
-- Target: STAFF_DIM
-- STAFF_DIM later applies Type 2 SCD logic for Role / BranchID.
-- ============================================================

CREATE OR REPLACE VIEW VW_STAFF AS
SELECT
    StaffID,
    StaffName,
    StaffEmail,
    StaffPhoneNum,
    Role,
    MonthlySalary,
    HireDate,
    ResignedDate,
    BranchID
FROM STAFFS;


-- ============================================================
-- 4. PRODUCT
-- Sources:
--   PRODUCTS
--   PRODUCT_CATEGORIES
--   PRODUCT_PRICE_HISTORY
-- Target: PRODUCT_DIM
--
-- One row represents one historical product price/cost version.
-- This is required for PRODUCT_DIM Type 2 history.
-- ============================================================

CREATE OR REPLACE VIEW VW_PRODUCT AS
SELECT
    p.ProductID,
    p.ProductName,
    p.CategoryID,
    pc.CategoryName,
    p.UnitMeasure,
    p.LaunchDate,
    p.DiscontinuedDate,
    ph.PriceHistoryID,
    ph.SellingPrice,
    ph.UnitCost,
    ph.EffectiveFrom,
    NVL(ph.EffectiveTo, DATE '9999-12-31') AS EffectiveTo,
    CASE
        WHEN ph.EffectiveTo IS NULL THEN 'Y'
        ELSE 'N'
    END AS IsCurrentFlag
FROM PRODUCTS p
JOIN PRODUCT_CATEGORIES pc
    ON pc.CategoryID = p.CategoryID
JOIN PRODUCT_PRICE_HISTORY ph
    ON ph.ProductID = p.ProductID;


-- ============================================================
-- 5. PROMOTION
-- Source: PROMOTIONS
-- Target: PROMOTION_DIM
--
-- PROMOTION_PRODUCTS is not loaded as a dimension.
-- It remains a source validation table.
-- ============================================================

CREATE OR REPLACE VIEW VW_PROMOTION AS
SELECT
    PromotionID,
    PromotionName,
    PromotionType,
    DiscountValue,
    StartDate,
    EndDate,
    CampaignChannel,
    BudgetAmount
FROM PROMOTIONS;


-- ============================================================
-- 6. SUPPLIER
-- Source: SUPPLIERS
-- Target: SUPPLIER_DIM
-- ============================================================

CREATE OR REPLACE VIEW VW_SUPPLIER AS
SELECT
    SupplierID,
    SupplierName,
    SupplierEmail,
    SupplierPhoneNum,
    City,
    State
FROM SUPPLIERS;


-- ============================================================
-- 7. SALES
-- Sources:
--   ORDERS
--   ORDER_ITEMS
-- Target: SALES_FACT
--
-- Grain: one completed ORDER_ITEM.
-- Only COMPLETED orders are exposed to the sales ETL.
-- ============================================================

CREATE OR REPLACE VIEW VW_SALES AS
SELECT
    o.OrderID,
    oi.OrderItemID,
    o.OrderDateTime,
    TRUNC(CAST(o.OrderDateTime AS DATE)) AS OrderDate,
    o.CustomerID,
    o.BranchID,
    o.StaffID,
    o.SalesChannel,
    o.FulfillmentType,
    oi.ProductID,
    oi.PromotionID,
    oi.Quantity,
    oi.UnitSellingPrice,
    oi.UnitCost,
    oi.GrossAmount,
    oi.DiscountAmount,
    oi.NetAmount,
    ROUND(oi.Quantity * oi.UnitCost, 2) AS CostAmount,
    ROUND(oi.NetAmount - (oi.Quantity * oi.UnitCost), 2) AS GrossProfitAmount
FROM ORDERS o
JOIN ORDER_ITEMS oi
    ON oi.OrderID = o.OrderID
WHERE o.OrderStatus = 'COMPLETED';


-- ============================================================
-- 8. PURCHASE
-- Sources:
--   PURCHASE_ORDERS
--   PURCHASE_ORDER_ITEMS
-- Target: PURCHASE_FACT
--
-- Grain: one product line in one purchase order.
-- ============================================================

CREATE OR REPLACE VIEW VW_PURCHASE AS
SELECT
    po.PurchaseOrderID,
    po.OrderDate,
    po.ExpectedDeliveryDate,
    po.ReceivedDate,
    po.Status AS PurchaseStatus,
    po.SupplierID,
    po.BranchID,
    po.StaffID,
    poi.ProductID,
    poi.QuantityOrdered,
    poi.QuantityReceived,
    poi.UnitPurchaseCost,
    poi.LineTotal AS PurchaseLineAmount,
    CASE
        WHEN po.ReceivedDate IS NULL THEN NULL
        ELSE po.ReceivedDate - po.OrderDate
    END AS LeadTimeDays
FROM PURCHASE_ORDERS po
JOIN PURCHASE_ORDER_ITEMS poi
    ON poi.PurchaseOrderID = po.PurchaseOrderID;


-- ============================================================
-- 9. INVENTORY
-- Sources:
--   INVENTORY_MOVEMENTS
--   BRANCH_PRODUCTS
-- Target: INVENTORY_FACT
--
-- This view aggregates movements to:
--   Date x Branch x Product
--
-- OpeningQuantity and ClosingQuantity will be calculated later
-- by the ETL procedure because INVENTORY_FACT is a daily snapshot.
-- ============================================================

CREATE OR REPLACE VIEW VW_INVENTORY AS
SELECT
    TRUNC(CAST(im.MovementDateTime AS DATE)) AS InventoryDate,
    im.BranchID,
    im.ProductID,
    SUM(
        CASE
            WHEN im.MovementType = 'RECEIPT' THEN im.Quantity
            ELSE 0
        END
    ) AS ReceivedQuantity,
    SUM(
        CASE
            WHEN im.MovementType = 'SALE' THEN im.Quantity
            ELSE 0
        END
    ) AS SoldQuantity,
    SUM(
        CASE
            WHEN im.MovementType = 'RETURN_IN' THEN im.Quantity
            ELSE 0
        END
    ) AS ReturnInQuantity,
    bp.ReorderLevel,
    bp.ReorderQuantity,
    bp.StockedFromDate,
    bp.StockedUntilDate
FROM INVENTORY_MOVEMENTS im
JOIN BRANCH_PRODUCTS bp
    ON bp.BranchID = im.BranchID
   AND bp.ProductID = im.ProductID
GROUP BY
    TRUNC(CAST(im.MovementDateTime AS DATE)),
    im.BranchID,
    im.ProductID,
    bp.ReorderLevel,
    bp.ReorderQuantity,
    bp.StockedFromDate,
    bp.StockedUntilDate;


-- ============================================================
-- 10. PRODUCT RATING
-- Sources:
--   ORDER_ITEM_RATINGS
--   ORDER_ITEMS
--   ORDERS
-- Target: PRODUCT_RATING_FACT
-- ============================================================

CREATE OR REPLACE VIEW VW_RATING AS
SELECT
    r.RatingID,
    r.RatingDateTime,
    TRUNC(CAST(r.RatingDateTime AS DATE)) AS RatingDate,
    r.RatingScore,
    o.OrderID,
    oi.OrderItemID,
    o.CustomerID,
    o.BranchID,
    oi.ProductID
FROM ORDER_ITEM_RATINGS r
JOIN ORDER_ITEMS oi
    ON oi.OrderItemID = r.OrderItemID
JOIN ORDERS o
    ON o.OrderID = oi.OrderID;


-- ============================================================
-- 11. RETURN
-- Sources:
--   RETURN_REQUESTS
--   RETURN_ITEMS
--   ORDER_ITEMS
--   ORDERS
-- Target: RETURN_FACT
-- ============================================================

CREATE OR REPLACE VIEW VW_RETURN AS
SELECT
    ri.ReturnItemID,
    rr.ReturnID,
    o.OrderID,
    oi.OrderItemID,
    rr.RequestDate,
    rr.ProcessedDate,
    rr.StaffID,
    rr.ResolutionType,
    o.CustomerID,
    o.BranchID,
    oi.ProductID,
    TRUNC(CAST(o.OrderDateTime AS DATE)) AS OriginalOrderDate,
    ri.ReturnReason,
    ri.QuantityReturned,
    ri.RefundAmount,
    rr.RequestDate - TRUNC(CAST(o.OrderDateTime AS DATE))
        AS DaysFromSaleToReturn
FROM RETURN_REQUESTS rr
JOIN RETURN_ITEMS ri
    ON ri.ReturnID = rr.ReturnID
JOIN ORDER_ITEMS oi
    ON oi.OrderItemID = ri.OrderItemID
JOIN ORDERS o
    ON o.OrderID = rr.OrderID
   AND o.OrderID = oi.OrderID;


PROMPT
PROMPT ============================================================
PROMPT VIEW CREATION STATUS
PROMPT ============================================================

COLUMN object_name FORMAT A25
COLUMN status FORMAT A10

SELECT
    object_name,
    status
FROM user_objects
WHERE object_type = 'VIEW'
  AND object_name IN (
        'VW_CUSTOMER',
        'VW_BRANCH',
        'VW_STAFF',
        'VW_PRODUCT',
        'VW_PROMOTION',
        'VW_SUPPLIER',
        'VW_SALES',
        'VW_PURCHASE',
        'VW_INVENTORY',
        'VW_RATING',
        'VW_RETURN'
  )
ORDER BY object_name;


PROMPT
PROMPT ============================================================
PROMPT QUICK ROW-COUNT CHECK
PROMPT ============================================================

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


PROMPT
PROMPT ============================================================
PROMPT FRESHMART ETL SOURCE VIEWS COMPLETE
PROMPT ============================================================
