CREATE OR REPLACE VIEW VW_RPT_CHANNEL_FULFILLMENT AS
SELECT
    /* Date information */
    DD.date_key,
    DD.cal_date,
    DD.month_name,
    DD.cal_year_month,
    DD.cal_quarter,
    DD.cal_year_quarter,
    DD.cal_year,

    /* Branch information */
    BD.branch_key,
    BD.branchID,
    BD.branchName,
    BD.city,
    BD.state,

    /* Channel and fulfillment */
    SF.salesChannel,
    SF.fulfillmentType,

    /* Performance measures */
    COUNT(DISTINCT SF.orderID) AS total_orders,
    COUNT(SF.orderItemID) AS total_order_items,
    SUM(SF.quantitySold) AS total_units_sold,
    SUM(SF.grossSalesAmount) AS gross_sales_amount,
    SUM(SF.discountAmount) AS discount_amount,
    SUM(SF.netSalesAmount) AS net_sales_amount,
    SUM(SF.costAmount) AS cost_amount,
    SUM(SF.grossProfitAmount) AS gross_profit_amount

FROM SALES_FACT SF

JOIN DATE_DIM DD
    ON SF.date_key = DD.date_key

JOIN BRANCH_DIM BD
    ON SF.branch_key = BD.branch_key

GROUP BY
    DD.date_key,
    DD.cal_date,
    DD.month_name,
    DD.cal_year_month,
    DD.cal_quarter,
    DD.cal_year_quarter,
    DD.cal_year,
    BD.branch_key,
    BD.branchID,
    BD.branchName,
    BD.city,
    BD.state,
    SF.salesChannel,
    SF.fulfillmentType;