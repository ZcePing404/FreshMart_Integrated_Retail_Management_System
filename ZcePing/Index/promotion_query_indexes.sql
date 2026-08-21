/* ============================================================
   OPTIONAL PERFORMANCE INDEXES

   Check existing indexes before creating these. Do not create a
   duplicate index if your PK / existing DW indexes already cover
   the same leading columns.
   ============================================================ */

-- Helps find logical products used by each promotion.
CREATE INDEX IX_SF_PROMO_PRODUCT_DATE
    ON SALES_FACT (promotion_key, product_key, date_key);

-- Helps retrieve all fact rows for the product keys belonging to
-- a promoted logical product across PRE / DURING / POST windows.
CREATE INDEX IX_SF_PRODUCT_PROMO_DATE
    ON SALES_FACT (product_key, promotion_key, date_key);

-- Helps map one logical productID to its dimensional product keys.
CREATE INDEX IX_PD_PRODUCTID_KEY
    ON PRODUCT_DIM (productID, product_key);

-- Helps date-range access / date-key lookup if no equivalent index
-- already exists.
CREATE INDEX IX_DD_CALDATE_KEY
    ON DATE_DIM (cal_date, date_key);
