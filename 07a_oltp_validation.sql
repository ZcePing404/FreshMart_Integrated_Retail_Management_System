SET DEFINE OFF
SET PAGESIZE 100
SET LINESIZE 220
SET TAB OFF
SET FEEDBACK ON

PROMPT ============================================================
PROMPT OLTP VALIDATION
PROMPT ============================================================

PROMPT == TABLE COUNTS ==

SELECT 'CUSTOMERS' table_name, COUNT(*) row_count FROM CUSTOMERS UNION ALL
SELECT 'BRANCHES', COUNT(*) FROM BRANCHES UNION ALL
SELECT 'STAFFS', COUNT(*) FROM STAFFS UNION ALL
SELECT 'PRODUCT_CATEGORIES', COUNT(*) FROM PRODUCT_CATEGORIES UNION ALL
SELECT 'PRODUCTS', COUNT(*) FROM PRODUCTS UNION ALL
SELECT 'PRODUCT_PRICE_HISTORY', COUNT(*) FROM PRODUCT_PRICE_HISTORY UNION ALL
SELECT 'BRANCH_PRODUCTS', COUNT(*) FROM BRANCH_PRODUCTS UNION ALL
SELECT 'INVENTORY_MOVEMENTS', COUNT(*) FROM INVENTORY_MOVEMENTS UNION ALL
SELECT 'PROMOTIONS', COUNT(*) FROM PROMOTIONS UNION ALL
SELECT 'PROMOTION_PRODUCTS', COUNT(*) FROM PROMOTION_PRODUCTS UNION ALL
SELECT 'ORDERS', COUNT(*) FROM ORDERS UNION ALL
SELECT 'ORDER_ITEMS', COUNT(*) FROM ORDER_ITEMS UNION ALL
SELECT 'SUPPLIERS', COUNT(*) FROM SUPPLIERS UNION ALL
SELECT 'PURCHASE_ORDERS', COUNT(*) FROM PURCHASE_ORDERS UNION ALL
SELECT 'PURCHASE_ORDER_ITEMS', COUNT(*) FROM PURCHASE_ORDER_ITEMS UNION ALL
SELECT 'ORDER_ITEM_RATINGS', COUNT(*) FROM ORDER_ITEM_RATINGS UNION ALL
SELECT 'RETURN_REQUESTS', COUNT(*) FROM RETURN_REQUESTS UNION ALL
SELECT 'RETURN_ITEMS', COUNT(*) FROM RETURN_ITEMS;

PROMPT == EXPECT APPROXIMATELY 50,000 ORDERS TOTAL ==

SELECT COUNT(*) total_orders,
       SUM(CASE WHEN OrderDateTime < TIMESTAMP '2026-01-01 00:00:00' THEN 1 ELSE 0 END) initial_orders,
       SUM(CASE WHEN OrderDateTime >= TIMESTAMP '2026-01-01 00:00:00' THEN 1 ELSE 0 END) subsequent_orders
FROM ORDERS;

PROMPT == ORDER HEADER RECONCILIATION: EXPECT 0 MISMATCHES ==

SELECT COUNT(*) order_header_mismatches
FROM (
    SELECT o.OrderID
    FROM ORDERS o
    JOIN (
        SELECT OrderID,
               ROUND(SUM(GrossAmount),2) calc_subtotal,
               ROUND(SUM(DiscountAmount),2) calc_discount,
               ROUND(SUM(NetAmount),2) calc_total
        FROM ORDER_ITEMS
        GROUP BY OrderID
    ) x ON x.OrderID = o.OrderID
    WHERE o.SubtotalAmount <> x.calc_subtotal
       OR o.OrderDiscountAmount <> x.calc_discount
       OR o.GrandTotal <> x.calc_total
);

PROMPT == PURCHASE HEADER RECONCILIATION: EXPECT 0 MISMATCHES ==

SELECT COUNT(*) purchase_header_mismatches
FROM (
    SELECT p.PurchaseOrderID
    FROM PURCHASE_ORDERS p
    JOIN (
        SELECT PurchaseOrderID, ROUND(SUM(LineTotal),2) calc_total
        FROM PURCHASE_ORDER_ITEMS
        GROUP BY PurchaseOrderID
    ) x ON x.PurchaseOrderID = p.PurchaseOrderID
    WHERE p.TotalAmount <> x.calc_total
);

PROMPT == PROMOTION PRODUCT VALIDATION: EXPECT 0 INVALID LINKS ==

SELECT COUNT(*) invalid_promotion_item_links
FROM ORDER_ITEMS oi
WHERE oi.PromotionID IS NOT NULL
  AND NOT EXISTS (
      SELECT 1 FROM PROMOTION_PRODUCTS pp
      WHERE pp.PromotionID = oi.PromotionID
        AND pp.ProductID = oi.ProductID
  );

PROMPT == RETURN QUANTITY VALIDATION: EXPECT 0 INVALID ROWS ==

SELECT COUNT(*) invalid_return_quantities
FROM RETURN_ITEMS ri
JOIN ORDER_ITEMS oi ON oi.OrderItemID = ri.OrderItemID
WHERE ri.QuantityReturned > oi.Quantity;

PROMPT == REJECTED RETURN REFUND RULE: EXPECT 0 INVALID ROWS ==

SELECT COUNT(*) rejected_with_refund
FROM RETURN_ITEMS ri
JOIN RETURN_REQUESTS rr ON rr.ReturnID = ri.ReturnID
WHERE rr.ResolutionType = 'REJECTED'
  AND ri.RefundAmount <> 0;

PROMPT == MOVEMENT-DERIVED STOCK VS BRANCH_PRODUCTS: EXPECT 0 MISMATCHES ==

WITH mv AS (
    SELECT BranchID, ProductID,
           SUM(CASE WHEN MovementType IN ('RECEIPT','RETURN_IN') THEN Quantity ELSE -Quantity END) calc_qoh
    FROM INVENTORY_MOVEMENTS
    GROUP BY BranchID, ProductID
)
SELECT COUNT(*) stock_mismatches
FROM BRANCH_PRODUCTS bp
JOIN mv ON mv.BranchID = bp.BranchID AND mv.ProductID = bp.ProductID
WHERE bp.QuantityOnHand <> mv.calc_qoh;

PROMPT == COMPLETED SALES ONLY ARE EXPECTED TO CREATE SALE MOVEMENTS ==

SELECT o.OrderStatus, COUNT(*) order_item_count
FROM ORDERS o
JOIN ORDER_ITEMS oi ON oi.OrderID = o.OrderID
GROUP BY o.OrderStatus
ORDER BY o.OrderStatus;

PROMPT == YEARLY COMPLETED SALES TREND SOURCE CHECK ==

SELECT EXTRACT(YEAR FROM OrderDateTime) sales_year,
       COUNT(DISTINCT OrderID) orders,
       ROUND(SUM(GrandTotal),2) header_net_sales
FROM ORDERS
WHERE OrderStatus = 'COMPLETED'
GROUP BY EXTRACT(YEAR FROM OrderDateTime)
ORDER BY sales_year;

PROMPT == CHANNEL ADOPTION CHECK ==

SELECT EXTRACT(YEAR FROM OrderDateTime) sales_year,
       SalesChannel,
       COUNT(*) orders
FROM ORDERS
GROUP BY EXTRACT(YEAR FROM OrderDateTime), SalesChannel
ORDER BY sales_year, SalesChannel;

PROMPT == DELIBERATE DIRTY SOURCE CASES (EXPECTED AFTER SUBSEQUENT SCRIPT) ==

-- These rows are meant to look wrong: the incremental ETL is graded on scrubbing them.
-- Without COLUMN formatting the declared VARCHAR2 widths (80-150 chars) blow past LINESIZE
-- and every row wraps over three or four physical lines, which hides the very defects the
-- section exists to display. Widths below are sized to the values, and each column stays
-- left-justified so the deliberate leading and internal spacing remains visible.

CLEAR COLUMNS
COLUMN CustomerID    FORMAT A12 HEADING 'Customer ID'
COLUMN CustomerName  FORMAT A22 HEADING 'Customer Name'
COLUMN date_of_birth FORMAT A13 HEADING 'Date Of Birth'
COLUMN SupplierID    FORMAT A11 HEADING 'Supplier ID'
COLUMN SupplierEmail FORMAT A33 HEADING 'Supplier Email'
COLUMN ProductID     FORMAT A10 HEADING 'Product ID'
COLUMN ProductName   FORMAT A24 HEADING 'Product Name'
COLUMN BranchID      FORMAT A10 HEADING 'Branch ID'
COLUMN City          FORMAT A18 HEADING 'City'

-- DateOfBirth is printed with an explicit four-digit year: the point of this check is that
-- the date is in the future, and the default DD-MON-RR mask renders 2035 as a bare "35".
SELECT CustomerID,
       CustomerName,
       TO_CHAR(DateOfBirth, 'DD-MON-YYYY') AS date_of_birth
FROM CUSTOMERS
WHERE DateOfBirth > SYSDATE;

SELECT SupplierID, SupplierEmail, City FROM SUPPLIERS WHERE SupplierID = 'SUP03';
SELECT ProductID, ProductName FROM PRODUCTS WHERE ProductID = 'P032';
SELECT BranchID, City FROM BRANCHES WHERE BranchID = 'B002';

CLEAR COLUMNS

PROMPT END DATA VALIDATION
PROMPT ============================================================
