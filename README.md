# FreshMart Data Warehouse Assignment — Execution Guide

## 1. Project Workflow

The project simulates a real data warehouse environment:

```text
Create OLTP structure
    ↓
Initial historical OLTP data
    ↓
Create OLAP structure
    ↓
Create ETL source views
    ↓
Define inital ETL procedures (SELECT, INSERT and PROCEDURE)
    ↓
Execute initial historical ETL into OLAP
    ↓
New / changed / dirty OLTP data
    ↓
OLTP validation
    ↓
Define incremental ETL procedures (data cleaning + SCD Type 2)
    ↓
Execute procedures to OLAP
    ↓
Business analytics queries
```

---

# 2. SQL File Execution Order

## Optional: Reset Everything

### `00_reset.sql`

Use this only when you want to restart the FreshMart environment from the beginning.

It removes the existing FreshMart OLTP, OLAP, views, procedures, sequences, and related objects so the scripts can be executed again from a clean state.

Run:

```sql
@C:\your_file_path\00_reset.sql
```

> Warning: This deletes the existing FreshMart data in the current Oracle account.

---

## Step 1 — Create the OLTP Database

### `01_create_oltp.sql`

Creates the FreshMart operational / relational database tables.

Examples include:

- CUSTOMERS
- BRANCHES
- STAFFS
- PRODUCTS
- PRODUCT_CATEGORIES
- PRODUCT_PRICE_HISTORY
- ORDERS
- ORDER_ITEMS
- SUPPLIERS
- PURCHASE_ORDERS
- PURCHASE_ORDER_ITEMS
- INVENTORY_MOVEMENTS
- PROMOTIONS
- RETURN_REQUESTS
- RETURN_ITEMS
- ORDER_ITEM_RATINGS

Run:

```sql
@C:\your_file_path\01_create_oltp.sql
```

At this stage, the OLTP structure exists but contains no generated historical business data yet.

---

## Step 2 — Load Initial Historical OLTP Data

### `02_initial_oltp_data.sql`

Loads the first historical batch of synthetic FreshMart operational data.

This is the source dataset used for Task 2(a), Initial Loading.

The historical batch contains approximately:

- 45,000 orders
- related order items
- customers
- products
- branches
- staff
- suppliers
- purchase orders
- inventory movements
- promotions
- product ratings
- returns

Run:

```sql
@C:\your_file_path\02_initial_oltp_data.sql
```

A basic check can be performed with:

```sql
SELECT COUNT(*) FROM ORDERS;
```

The result should be approximately 45,000 orders.

---

## Step 3 — Create the OLAP / Data Warehouse

### `03_create_olap.sql`

Creates the FreshMart data warehouse.

The warehouse contains dimension tables such as:

- DATE_DIM
- CUSTOMER_DIM
- BRANCH_DIM
- STAFF_DIM
- PRODUCT_DIM
- PROMOTION_DIM
- SUPPLIER_DIM

and fact tables such as:

- SALES_FACT
- PURCHASE_FACT
- INVENTORY_FACT
- PRODUCT_RATING_FACT
- RETURN_FACT

CUSTOMER_DIM, STAFF_DIM, and PRODUCT_DIM are designed to support Type 2 Slowly Changing Dimension history.

Run:

```sql
@C:\your_file_path\03_create_olap.sql
```

At this stage, the OLAP tables should exist but should still be empty.

---

## Step 4 — Create ETL Source Views

### `04_create_views.sql`

Creates simplified source views over the OLTP database for ETL.

The views include:

- VW_CUSTOMER
- VW_BRANCH
- VW_STAFF
- VW_PRODUCT
- VW_PROMOTION
- VW_SUPPLIER
- VW_SALES
- VW_PURCHASE
- VW_INVENTORY
- VW_RATING
- VW_RETURN

The views do not physically copy data.

They provide a simplified extraction layer between OLTP and OLAP.

Example:

```text
ORDERS + ORDER_ITEMS
        ↓
     VW_SALES
        ↓
 ETL Procedure
        ↓
   SALES_FACT
```

Run:

```sql
@C:\your_file_path\04_create_views.sql
```

The views automatically reflect later changes made to the underlying OLTP tables.

Therefore, the views do **not** need to be recreated when new OLTP data is added.

---

## Step 5 — Define Initial ETL Procedures

### `05_define_procedures.sql`

Defines the stored procedures used for the first historical warehouse load.

Examples:

- PR_LOAD_DATE
- PR_LOAD_CUSTOMER
- PR_LOAD_BRANCH
- PR_LOAD_STAFF
- PR_LOAD_PRODUCT
- PR_LOAD_PROMOTION
- PR_LOAD_SUPPLIER
- PR_LOAD_SALES
- PR_LOAD_PURCHASE
- PR_LOAD_INVENTORY
- PR_LOAD_RATING
- PR_LOAD_RETURN

It also defines:

```text
PR_INITIAL_ETL
```

`PR_INITIAL_ETL` is the master procedure that calls the individual procedures in the correct order.

The general logic is:

```text
Views
  ↓
SELECT / transformation
  ↓
INSERT into dimensions
  ↓
INSERT into facts
```

Run:

```sql
@C:\your_file_path\05_define_procedures.sql
```

This file defines the ETL programs only. It does not perform the historical load by itself.

---

## Step 6 — Execute the Initial ETL

### `06_initial_etl.sql`

Executes:

```sql
EXEC PR_INITIAL_ETL;
```

This performs Task 2(a), the first-time historical load.

The load order is:

```text
DATE_DIM
    ↓
Dimension Tables
    ↓
Fact Tables
```

Dimensions are loaded before facts because fact tables require dimension surrogate keys.

This script also performs checks such as:

- procedure status
- source-view row counts
- OLAP row counts
- dimension reconciliation
- fact reconciliation
- SCD current-row checks
- inventory balance validation
- basic OLAP quality checks

Run:

```sql
@C:\your_file_path\06_initial_etl.sql
```

The main reconciliation checks should show `PASS`.

Do not continue to the new OLTP batch if the initial ETL fails.

---

# 3. New Data Simulation

## Step 7 — Add New / Changed / Dirty OLTP Data

### `07_new_oltp_data.sql`

This file simulates later activity in the FreshMart operational database.

It adds approximately 5,000 later orders and other new operational records.

It also introduces changes needed for subsequent ETL testing, including:

- customer membership-tier changes
- staff role / branch changes
- new product price and cost versions
- new transactions
- new purchases
- new ratings
- new returns
- new inventory activity

The file also contains deliberately dirty but database-valid source values.

Examples include:

```text
Customer name:
"  nUr aIsYaH tan  "

Branch city:
"petaling  jaya"

Product name:
"  BODY wash 650ml  "

Staff phone:
" 012  345-6789 "

Supplier email:
sales(at)easternharvest.example

Invalid customer date of birth:
2035-01-01
```

These records exist intentionally so the next ETL stage can demonstrate data scrubbing and validation.

Run:

```sql
@C:\your_file_path\07_new_oltp_data.sql
```

After this file:

```text
OLTP = initial data + new/changed/dirty data

OLAP = still contains only the initial historical ETL load
```

Do **not** rerun `PR_INITIAL_ETL`.

---

# 4. Step 7A — Validate the New OLTP Source

### `07a_oltp_validation.sql`

This script validates the OLTP source before the incremental ETL begins.

It checks areas such as:

- OLTP table row counts
- order header and order-item reconciliation
- purchase-order reconciliation
- return quantity validity
- rejected-return refund rules
- inventory consistency
- source trends
- deliberately dirty source cases

This file is a **validation script only**.

It does not:

- clean the source data
- modify OLAP
- execute incremental ETL
- create SCD Type 2 rows

Run:

```sql
@C:\your_file_path\07a_oltp_validation.sql
```

Important integrity checks should normally return zero invalid/mismatched rows unless the section is specifically displaying deliberate dirty-data cases.

---