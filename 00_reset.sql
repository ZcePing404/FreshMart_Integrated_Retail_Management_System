SET SERVEROUTPUT ON;

BEGIN
    -- Drop ETL views
    FOR r IN (
        SELECT view_name
        FROM user_views
        WHERE view_name IN (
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
    )
    LOOP
        EXECUTE IMMEDIATE 'DROP VIEW ' || r.view_name;
    END LOOP;

    -- Drop FreshMart OLAP + OLTP tables
    FOR r IN (
        SELECT table_name
        FROM user_tables
        WHERE table_name IN (
            -- OLAP
            'DATE_DIM',
            'CUSTOMER_DIM',
            'BRANCH_DIM',
            'STAFF_DIM',
            'PRODUCT_DIM',
            'PROMOTION_DIM',
            'SUPPLIER_DIM',
            'SALES_FACT',
            'INVENTORY_FACT',
            'PURCHASE_FACT',
            'PRODUCT_RATING_FACT',
            'RETURN_FACT',

            -- OLTP
            'CUSTOMERS',
            'BRANCHES',
            'STAFFS',
            'PRODUCT_CATEGORIES',
            'PRODUCTS',
            'PRODUCT_PRICE_HISTORY',
            'BRANCH_PRODUCTS',
            'INVENTORY_MOVEMENTS',
            'PROMOTIONS',
            'PROMOTION_PRODUCTS',
            'ORDERS',
            'ORDER_ITEMS',
            'SUPPLIERS',
            'PURCHASE_ORDERS',
            'PURCHASE_ORDER_ITEMS',
            'ORDER_ITEM_RATINGS',
            'RETURN_REQUESTS',
            'RETURN_ITEMS'
        )
    )
    LOOP
        EXECUTE IMMEDIATE
            'DROP TABLE ' || r.table_name ||
            ' CASCADE CONSTRAINTS PURGE';
    END LOOP;

    -- Drop OLAP sequences
    FOR r IN (
        SELECT sequence_name
        FROM user_sequences
        WHERE sequence_name IN (
            'DATE_SEQ',
            'CUSTOMER_DIM_SEQ',
            'BRANCH_DIM_SEQ',
            'STAFF_DIM_SEQ',
            'PRODUCT_DIM_SEQ',
            'PROMOTION_DIM_SEQ',
            'SUPPLIER_DIM_SEQ'
        )
    )
    LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE ' || r.sequence_name;
    END LOOP;

    DBMS_OUTPUT.PUT_LINE('FreshMart reset completed.');
END;
/