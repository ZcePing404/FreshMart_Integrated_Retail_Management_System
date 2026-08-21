SET DEFINE OFF
SET SQLBLANKLINES ON
SET FEEDBACK ON
SET PAGESIZE 100
SET LINESIZE 220

PROMPT
PROMPT ETL SOURCE VIEWS
PROMPT ============================================================



-- CUSTOMER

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


-- BRANCH

CREATE OR REPLACE VIEW VW_BRANCH AS
SELECT
    BranchID,
    BranchName,
    City,
    State,
    OpeningDate,
    ClosingDate
FROM BRANCHES;



-- STAFF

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



-- PRODUCT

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
JOIN PRODUCT_CATEGORIES pc ON pc.CategoryID = p.CategoryID
JOIN PRODUCT_PRICE_HISTORY ph ON ph.ProductID = p.ProductID;



-- PROMOTION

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



-- SUPPLIER

CREATE OR REPLACE VIEW VW_SUPPLIER AS
SELECT
    SupplierID,
    SupplierName,
    SupplierEmail,
    SupplierPhoneNum,
    City,
    State
FROM SUPPLIERS;



-- SALES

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
JOIN ORDER_ITEMS oi ON oi.OrderID = o.OrderID
WHERE o.OrderStatus = 'COMPLETED';



-- PURCHASE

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
JOIN PURCHASE_ORDER_ITEMS poi ON poi.PurchaseOrderID = po.PurchaseOrderID;



-- INVENTORY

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
JOIN BRANCH_PRODUCTS bp ON bp.BranchID = im.BranchID
    AND bp.ProductID = im.ProductID
GROUP BY
    TRUNC(CAST(im.MovementDateTime AS DATE)),
    im.BranchID,
    im.ProductID,
    bp.ReorderLevel,
    bp.ReorderQuantity,
    bp.StockedFromDate,
    bp.StockedUntilDate;



-- PRODUCT RATING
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
JOIN ORDER_ITEMS oi ON oi.OrderItemID = r.OrderItemID
JOIN ORDERS o ON o.OrderID = oi.OrderID;



-- RETURN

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
JOIN RETURN_ITEMS ri ON ri.ReturnID = rr.ReturnID
JOIN ORDER_ITEMS oi ON oi.OrderItemID = ri.OrderItemID
JOIN ORDERS o ON o.OrderID = rr.OrderID
    AND o.OrderID = oi.OrderID;


PROMPT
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
PROMPT ETL SOURCE VIEWS COMPLETE
PROMPT ============================================================
