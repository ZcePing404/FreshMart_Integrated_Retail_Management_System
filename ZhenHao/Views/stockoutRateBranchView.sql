CREATE OR REPLACE VIEW VW_RPT_BRANCH_STOCKOUT_SUMMARY AS
SELECT
    branchID,
    branchName,

    COUNT(*) AS inventory_product_days,

    SUM(stockout_flag) AS stockout_product_days,

    SUM(low_stock_flag) AS low_stock_product_days,

    ROUND(
        SUM(stockout_flag) /
        COUNT(*) * 100,
        2
    ) AS stockout_rate_pct,

    ROUND(
        SUM(low_stock_flag) /
        COUNT(*) * 100,
        2
    ) AS low_stock_rate_pct,

    SUM(receivedQuantity) AS total_received,

    SUM(soldQuantity) AS total_sold,

    ROUND(
        SUM(net_sales_amount),
        2
    ) AS net_sales

FROM VW_RPT_STOCK_REPLENISHMENT

GROUP BY
    branchID,
    branchName;