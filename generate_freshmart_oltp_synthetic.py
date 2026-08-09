#!/usr/bin/env python3
"""
FreshMart OLTP synthetic-data generator
========================================

Purpose
-------
Generate deterministic Oracle SQL*Plus seed scripts for the FreshMart OLTP
schema defined in `01_freshmart_oltp_ddl_refined.sql`, while deliberately
embedding the trends required by
`02_task3_report_and_synthetic_trend_plan_3scd_refined.txt`.

The generator creates:
  1) 03_freshmart_oltp_initial_data.sql
     - Historical source data from 2020-01-01 through 2025-12-31
     - Default target: 45,000 ORDERS
  2) 04_freshmart_oltp_subsequent_data.sql
     - 2026 incremental source data
     - Default target: 5,000 ORDERS
     - SCD2-driving source changes for CUSTOMER, STAFF, PRODUCT price/cost
     - Intentionally dirty-but-constraint-valid source values for ETL scrubbing
  3) 05_freshmart_oltp_source_validation.sql
     - Oracle validation/reconciliation queries
  4) freshmart_synthetic_manifest.json
     - Counts, scenario IDs, SCD changes, dirty-data cases

Important design choices
------------------------
* Uses Python standard library only.
* Does NOT connect to Oracle. It writes SQL scripts that can be executed by
  SQL*Plus after the OLTP DDL script.
* All generated rows are validated in Python before SQL files are written.
* Dirty data in the subsequent batch is semantic/formatting dirtiness that
  remains valid under the OLTP table constraints. This allows Oracle to accept
  the source data while Task 2(b) ETL demonstrates scrubbing/validation.
* SALES inventory movement is created only for COMPLETED orders.
* ORDER header totals reconcile to ORDER_ITEMS.
* PURCHASE_ORDER header totals reconcile to PURCHASE_ORDER_ITEMS.
* REJECTED returns always have zero refund.
* Promotion usage is restricted to products listed in PROMOTION_PRODUCTS.
* PRODUCT_PRICE_HISTORY periods do not overlap.
* BRANCH_PRODUCTS.QuantityOnHand is set to the movement-derived stock balance.

Usage
-----
    python generate_freshmart_oltp_synthetic.py

Optional:
    python generate_freshmart_oltp_synthetic.py \
        --out-dir ./generated \
        --seed 3003 \
        --initial-orders 45000 \
        --subsequent-orders 5000

Then in SQL*Plus:
    @01_freshmart_oltp_ddl_refined.sql
    @generated/03_freshmart_oltp_initial_data.sql
    -- run Task 2(a) initial OLAP ETL here
    @generated/04_freshmart_oltp_subsequent_data.sql
    -- run Task 2(b) incremental OLAP ETL here
    @generated/05_freshmart_oltp_source_validation.sql
"""

from __future__ import annotations

import argparse
import bisect
import json
import math
import random
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
from typing import Any, Iterable, Sequence


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

DATA_START = date(2020, 1, 1)
INITIAL_CUTOFF = date(2025, 12, 31)
SUBSEQUENT_START = date(2026, 1, 1)
DATA_END = date(2026, 5, 31)

MONEY_Q = Decimal("0.01")


def money(value: Any) -> Decimal:
    return Decimal(str(value)).quantize(MONEY_Q, rounding=ROUND_HALF_UP)


def clamp(v: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, v))


def daterange(start: date, end: date) -> Iterable[date]:
    cur = start
    while cur <= end:
        yield cur
        cur += timedelta(days=1)


def random_date(rng: random.Random, start: date, end: date) -> date:
    if end < start:
        return start
    return start + timedelta(days=rng.randint(0, (end - start).days))


def sql_literal(value: Any) -> str:
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, datetime):
        return "TO_TIMESTAMP('{}','YYYY-MM-DD HH24:MI:SS')".format(
            value.strftime("%Y-%m-%d %H:%M:%S")
        )
    if isinstance(value, date):
        return "DATE '{}'".format(value.isoformat())
    if isinstance(value, Decimal):
        return format(value, "f")
    if isinstance(value, (int, float)):
        return str(value)
    s = str(value).replace("'", "''")
    return "'{}'".format(s)


class WeightedPool:
    """O(log n) weighted random choice for reusable item pools."""

    def __init__(self, items: Sequence[Any], weights: Sequence[float]):
        if len(items) != len(weights) or not items:
            raise ValueError("WeightedPool requires non-empty equal-length items/weights")
        self.items = list(items)
        self.cum = []
        total = 0.0
        for w in weights:
            if w < 0:
                raise ValueError("Negative weight")
            total += w
            self.cum.append(total)
        if total <= 0:
            raise ValueError("All weights are zero")
        self.total = total

    def choice(self, rng: random.Random):
        x = rng.random() * self.total
        idx = bisect.bisect_left(self.cum, x)
        return self.items[min(idx, len(self.items) - 1)]


# ---------------------------------------------------------------------------
# SQL writer
# ---------------------------------------------------------------------------


class SqlWriter:
    def __init__(self, path: Path, title: str):
        self.path = path
        self.f = path.open("w", encoding="utf-8", newline="\n")
        self.f.write("SET DEFINE OFF\n")
        self.f.write("SET SQLBLANKLINES ON\n")
        self.f.write("SET SERVEROUTPUT ON SIZE UNLIMITED\n")
        self.f.write("SET FEEDBACK ON\n")
        self.f.write("WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK\n\n")
        self.f.write("PROMPT ============================================================\n")
        self.f.write(f"PROMPT {title}\n")
        self.f.write("PROMPT ============================================================\n\n")

    def prompt(self, text: str):
        self.f.write(f"\nPROMPT {text}\n")

    def comment(self, text: str):
        for line in text.splitlines():
            self.f.write(f"-- {line}\n")

    def statement(self, sql: str):
        self.f.write(sql.rstrip() + "\n")

    def insert_rows(
        self,
        table: str,
        columns: Sequence[str],
        rows: Sequence[Sequence[Any]],
        batch_size: int = 100,
    ):
        if not rows:
            self.comment(f"No rows for {table} in this batch.")
            return
        self.prompt(f"Loading {table}: {len(rows):,} row(s)")
        cols = ", ".join(columns)
        for start in range(0, len(rows), batch_size):
            chunk = rows[start : start + batch_size]
            self.f.write("INSERT ALL\n")
            for row in chunk:
                vals = ", ".join(sql_literal(v) for v in row)
                self.f.write(f"  INTO {table} ({cols}) VALUES ({vals})\n")
            self.f.write("SELECT 1 FROM DUAL;\n")
        self.f.write("COMMIT;\n")

    def close(self):
        self.f.write("\nPROMPT Completed successfully.\n")
        self.f.write("COMMIT;\n")
        self.f.close()


# ---------------------------------------------------------------------------
# Master-data definitions
# ---------------------------------------------------------------------------


CATEGORIES = [
    ("CAT01", "Staples"),
    ("CAT02", "Beverages"),
    ("CAT03", "Dairy & Chilled"),
    ("CAT04", "Snacks"),
    ("CAT05", "Household"),
    ("CAT06", "Personal Care"),
    ("CAT07", "Fresh & Perishable"),
    ("CAT08", "Frozen & Convenience"),
]

# name, category, unit, base selling price, base unit cost, demand popularity
PRODUCT_SPECS = [
    ("Jasmine Rice 5KG", "CAT01", "BAG", 28.90, 22.20, 2.00),
    ("Brown Rice 2KG", "CAT01", "BAG", 18.90, 14.30, 1.10),
    ("Wheat Flour 1KG", "CAT01", "BAG", 4.20, 3.10, 1.55),
    ("Fine Sugar 1KG", "CAT01", "BAG", 3.20, 2.50, 1.70),
    ("Cooking Oil 2KG", "CAT01", "BOTTLE", 15.90, 12.80, 1.85),
    ("Instant Noodles 5-Pack", "CAT01", "PACK", 7.90, 5.40, 1.80),
    ("Mineral Water 1.5L", "CAT02", "BOTTLE", 2.50, 1.20, 1.85),
    ("Orange Juice 1L", "CAT02", "BOTTLE", 8.90, 5.90, 1.15),
    ("Ground Coffee 250G", "CAT02", "PACK", 14.90, 9.20, 1.00),
    ("Black Tea 50 Bags", "CAT02", "BOX", 9.90, 6.20, 0.90),
    ("Cola 1.5L", "CAT02", "BOTTLE", 4.80, 2.60, 1.30),
    ("Soy Milk 1L", "CAT02", "BOTTLE", 6.50, 4.10, 1.05),
    ("Fresh Milk 1L", "CAT03", "BOTTLE", 7.50, 5.20, 1.40),
    ("UHT Milk 1L", "CAT03", "BOTTLE", 6.90, 4.80, 1.30),
    ("Greek Yogurt 4-Pack", "CAT03", "PACK", 12.90, 8.00, 0.85),
    ("Cheddar Cheese 200G", "CAT03", "PACK", 13.90, 8.90, 0.80),
    ("Butter 250G", "CAT03", "PACK", 11.90, 8.30, 0.85),
    ("Grade A Eggs 10PCS", "CAT03", "PACK", 6.80, 5.30, 1.55),
    ("Potato Chips 150G", "CAT04", "PACK", 7.50, 3.90, 1.05),
    ("Chocolate Bar 100G", "CAT04", "PACK", 6.90, 3.20, 0.95),
    ("Butter Biscuits", "CAT04", "BOX", 8.90, 4.50, 1.00),
    ("Wholegrain Crackers", "CAT04", "BOX", 7.90, 4.10, 0.80),
    ("Roasted Mixed Nuts", "CAT04", "TIN", 16.90, 9.80, 0.65),
    ("Fruit Candy Pack", "CAT04", "PACK", 4.90, 2.10, 0.75),
    ("Laundry Detergent 2KG", "CAT05", "BAG", 18.90, 12.50, 1.00),
    ("Dishwashing Liquid 900ML", "CAT05", "BOTTLE", 7.90, 4.50, 1.10),
    ("Facial Tissue 5-Box", "CAT05", "PACK", 15.90, 10.20, 1.20),
    ("Trash Bags 30PCS", "CAT05", "PACK", 9.90, 5.80, 0.85),
    ("Floor Cleaner 1L", "CAT05", "BOTTLE", 8.90, 5.20, 0.80),
    ("Kitchen Sponges 5PCS", "CAT05", "PACK", 5.90, 2.80, 0.75),
    ("Shampoo 650ML", "CAT06", "BOTTLE", 19.90, 11.50, 0.85),
    ("Body Wash 650ML", "CAT06", "BOTTLE", 16.90, 9.50, 0.90),
    ("Toothpaste 175G", "CAT06", "BOX", 8.90, 4.70, 1.10),
    ("Bath Soap 4-Pack", "CAT06", "PACK", 7.50, 3.60, 1.05),
    ("Deodorant 50ML", "CAT06", "BOTTLE", 12.90, 6.80, 0.70),
    ("Sanitary Pads 16PCS", "CAT06", "PACK", 13.90, 8.20, 0.95),
    ("Wholemeal Bread", "CAT07", "PACK", 4.80, 2.80, 1.45),
    ("Bananas 1KG", "CAT07", "BAG", 6.90, 4.60, 1.25),
    ("Red Apples 6PCS", "CAT07", "PACK", 10.90, 7.00, 1.00),
    ("Chicken Breast 500G", "CAT07", "PACK", 13.90, 10.20, 1.35),
    ("Fresh Tofu 300G", "CAT07", "PACK", 4.50, 2.80, 1.10),
    ("Salad Mix 250G", "CAT07", "PACK", 8.90, 5.60, 0.70),
    ("Frozen Chicken Nuggets", "CAT08", "PACK", 17.90, 11.80, 1.05),
    ("Frozen Dumplings", "CAT08", "PACK", 15.90, 10.20, 0.90),
    ("Vanilla Ice Cream 1L", "CAT08", "BOX", 14.90, 8.50, 0.90),
    ("Frozen Mixed Vegetables", "CAT08", "PACK", 9.90, 6.20, 0.80),
    ("Canned Tuna 4-Pack", "CAT08", "CAN", 18.90, 12.40, 0.70),
    ("Breakfast Cereal 500G", "CAT08", "BOX", 16.90, 10.30, 0.75),
]

BRANCH_SPECS = [
    # id, name, city, state, opening, closing-final, base demand, annual growth
    ("B001", "KL Central", "Kuala Lumpur", "Kuala Lumpur", date(2018, 3, 1), None, 1.85, 1.02),
    ("B002", "Petaling Jaya", "Petaling Jaya", "Selangor", date(2019, 6, 15), None, 1.45, 1.07),
    ("B003", "Shah Alam", "Shah Alam", "Selangor", date(2020, 2, 10), None, 1.20, 1.00),
    ("B004", "Johor Bahru", "Johor Bahru", "Johor", date(2020, 11, 20), None, 1.10, 1.08),
    ("B005", "George Town", "George Town", "Penang", date(2021, 5, 5), None, 1.00, 1.06),
    ("B006", "Kota Kinabalu", "Kota Kinabalu", "Sabah", date(2024, 1, 15), None, 0.52, 1.22),
    ("B007", "Melaka Raya", "Melaka City", "Melaka", date(2021, 9, 1), date(2026, 4, 30), 0.78, 1.04),
]

SUPPLIER_SPECS = [
    ("SUP01", "Peninsula Value Foods Sdn Bhd", "procurement@penvalue.example", "+603-55110001", "Shah Alam", "Selangor"),
    ("SUP02", "Prime Fulfilment Trading", "orders@primefulfil.example", "+603-77220002", "Petaling Jaya", "Selangor"),
    ("SUP03", "Eastern Harvest Supply", "sales@easternharvest.example", "+607-33130003", "Johor Bahru", "Johor"),
    ("SUP04", "Northern Choice Distribution", "service@northernchoice.example", "+604-22040004", "George Town", "Penang"),
    ("SUP05", "Borneo Fresh Logistics", "orders@borneofresh.example", "+6088-550005", "Kota Kinabalu", "Sabah"),
    ("SUP06", "Everyday Household Supply", "hello@everydayhouse.example", "+603-61560006", "Sungai Buloh", "Selangor"),
    ("SUP07", "CarePlus Consumer Products", "trade@careplus.example", "+603-80770007", "Puchong", "Selangor"),
    ("SUP08", "Metro Frozen & Convenience", "orders@metrofrozen.example", "+603-92880008", "Cheras", "Kuala Lumpur"),
]

SUPPLIER_CATEGORY_MAP = {
    "SUP01": {"CAT01", "CAT02", "CAT03"},
    "SUP02": {"CAT01", "CAT02", "CAT03", "CAT04"},
    "SUP03": {"CAT01", "CAT04", "CAT07"},
    "SUP04": {"CAT02", "CAT03", "CAT04", "CAT08"},
    "SUP05": {"CAT03", "CAT07", "CAT08"},
    "SUP06": {"CAT05", "CAT08"},
    "SUP07": {"CAT06", "CAT05"},
    "SUP08": {"CAT04", "CAT08"},
}

FIRST_NAMES_MALE = [
    "Aiman", "Amir", "Arif", "Daniel", "Faiz", "Hakim", "Hafiz", "Irfan", "Jason", "Jun Wei",
    "Kumar", "Lucas", "Marcus", "Muhammad", "Nazri", "Raymond", "Rizal", "Suresh", "Wei Jian", "Zhi Hao",
]
FIRST_NAMES_FEMALE = [
    "Aisyah", "Alicia", "Amelia", "Cheryl", "Farah", "Hannah", "Jia Min", "Kavitha", "Mei Ling", "Nadia",
    "Nurul", "Priya", "Samantha", "Sarah", "Siti", "Sofia", "Tanisha", "Wei Ting", "Xin Yi", "Yasmin",
]
LAST_NAMES = [
    "Abdullah", "Ahmad", "Aziz", "Chong", "Goh", "Hassan", "Ibrahim", "Ismail", "Kaur", "Koh",
    "Kumar", "Lee", "Lim", "Low", "Ng", "Ong", "Rahman", "Singh", "Tan", "Wong",
]


# ---------------------------------------------------------------------------
# Generator
# ---------------------------------------------------------------------------


class FreshMartGenerator:
    def __init__(self, seed: int, initial_orders: int, subsequent_orders: int):
        self.rng = random.Random(seed)
        self.seed = seed
        self.initial_orders_target = initial_orders
        self.subsequent_orders_target = subsequent_orders

        # Table row stores
        self.branches: list[dict] = []
        self.customers: list[dict] = []
        self.staffs: list[dict] = []
        self.categories: list[dict] = []
        self.products: list[dict] = []
        self.price_histories: list[dict] = []
        self.suppliers: list[dict] = []
        self.promotions: list[dict] = []
        self.promotion_products: list[dict] = []
        self.purchase_orders: list[dict] = []
        self.purchase_order_items: list[dict] = []
        self.orders: list[dict] = []
        self.order_items: list[dict] = []
        self.ratings: list[dict] = []
        self.return_requests: list[dict] = []
        self.return_items: list[dict] = []
        self.inventory_movements: list[dict] = []
        self.branch_products: list[dict] = []

        # Scenario metadata
        self.customer_upgrades: list[dict] = []
        self.staff_changes: list[dict] = []
        self.dirty_cases: list[dict] = []
        self.branch_closure_change = {"BranchID": "B007", "ClosingDate": date(2026, 4, 30)}

        # Indices/helpers
        self.branch_by_id: dict[str, dict] = {}
        self.customer_by_id: dict[str, dict] = {}
        self.staff_by_id: dict[str, dict] = {}
        self.product_by_id: dict[str, dict] = {}
        self.supplier_by_id: dict[str, dict] = {}
        self.promo_by_id: dict[str, dict] = {}
        self.price_by_product: dict[str, list[dict]] = defaultdict(list)
        self.products_by_category: dict[str, list[dict]] = defaultdict(list)
        self.customer_pools: dict[int, WeightedPool] = {}

        self.next_ids = defaultdict(int)

        # Complete movement-derived stock after opening/receipts/sales/returns.
        self._stock_for_sale: dict[tuple[str, str], int] = defaultdict(int)
        self._supply_events: list[tuple[datetime, str, str, int]] = []
        self._supply_idx = 0

    def new_id(self, prefix: str, width: int) -> str:
        self.next_ids[prefix] += 1
        return f"{prefix}{self.next_ids[prefix]:0{width}d}"

    # ------------------------------
    # Master data
    # ------------------------------

    def generate_master_data(self):
        self._generate_branches()
        self._generate_categories_products_prices()
        self._generate_suppliers()
        self._generate_customers()
        self._generate_staff()
        self._generate_promotions()
        self._build_customer_pools()

    def _generate_branches(self):
        for bid, name, city, state_, opening, closing, base, growth in BRANCH_SPECS:
            row = {
                "BranchID": bid,
                "BranchName": name,
                "City": city,
                "State": state_,
                "OpeningDate": opening,
                "ClosingDate": closing,
                "BaseDemand": base,
                "Growth": growth,
            }
            self.branches.append(row)
            self.branch_by_id[bid] = row

    def _generate_categories_products_prices(self):
        self.categories = [
            {"CategoryID": cid, "CategoryName": cname} for cid, cname in CATEGORIES
        ]
        for i, spec in enumerate(PRODUCT_SPECS, start=1):
            name, cat, unit, sell, cost, pop = spec
            pid = f"P{i:03d}"
            # Two products are introduced in the subsequent batch.
            if pid in {"P047", "P048"}:
                launch = date(2026, 1, 15)
            elif pid in {"P043", "P044"}:
                launch = date(2023, 3, 1)
            else:
                launch = date(2019, 1, 1)
            row = {
                "ProductID": pid,
                "ProductName": name,
                "CategoryID": cat,
                "UnitMeasure": unit,
                "LaunchDate": launch,
                "DiscontinuedDate": None,
                "BaseSellingPrice": money(sell),
                "BaseUnitCost": money(cost),
                "Popularity": pop,
            }
            self.products.append(row)
            self.product_by_id[pid] = row
            self.products_by_category[cat].append(row)

        # Create product price histories. Stable controls remain unchanged.
        stable_ids = {"P003", "P007", "P011", "P018", "P022", "P027", "P032", "P038", "P044"}
        mild_change_ids = {"P002", "P005", "P009", "P012", "P016", "P025", "P029", "P033", "P036", "P043"}
        for p in self.products:
            pid = p["ProductID"]
            versions: list[tuple[date, Decimal, Decimal]] = [
                (p["LaunchDate"], p["BaseSellingPrice"], p["BaseUnitCost"])
            ]
            if pid in mild_change_ids and p["LaunchDate"] <= date(2023, 1, 1):
                versions.append((date(2023, 7, 1), money(p["BaseSellingPrice"] * Decimal("1.05")), money(p["BaseUnitCost"] * Decimal("1.04"))))
            if pid == "P001":  # necessity: +9% price, weak demand reaction
                versions.append((date(2024, 7, 1), money(p["BaseSellingPrice"] * Decimal("1.09")), money(p["BaseUnitCost"] * Decimal("1.05"))))
            if pid == "P014":  # elastic/discretionary comparison product
                versions.append((date(2024, 7, 1), money(p["BaseSellingPrice"] * Decimal("1.10")), money(p["BaseUnitCost"] * Decimal("1.05"))))
            if pid == "P020":  # temporary cost squeeze before selling-price response
                versions.append((date(2024, 3, 1), p["BaseSellingPrice"], money(p["BaseUnitCost"] * Decimal("1.12"))))
                versions.append((date(2024, 6, 1), money(p["BaseSellingPrice"] * Decimal("1.08")), money(p["BaseUnitCost"] * Decimal("1.12"))))
            if pid not in stable_ids and pid not in {"P001", "P014", "P020", "P047", "P048"} and self.rng.random() < 0.22:
                # Small 2025 inflation for a subset; keep many stable controls.
                last_sell, last_cost = versions[-1][1], versions[-1][2]
                versions.append((date(2025, 4, 1), money(last_sell * Decimal("1.04")), money(last_cost * Decimal("1.05"))))

            # 2026 changes are deliberately held for subsequent-load simulation.
            if pid in {"P002", "P007", "P014", "P020", "P025", "P033"}:
                last_sell, last_cost = versions[-1][1], versions[-1][2]
                versions.append((date(2026, 1, 10), money(last_sell * Decimal("1.06")), money(last_cost * Decimal("1.05"))))

            versions = sorted({v[0]: v for v in versions}.values(), key=lambda x: x[0])
            for j, (eff, sp, uc) in enumerate(versions):
                eff_to = versions[j + 1][0] - timedelta(days=1) if j + 1 < len(versions) else None
                ph = {
                    "PriceHistoryID": self.new_id("PH", 6),
                    "ProductID": pid,
                    "EffectiveFrom": eff,
                    "EffectiveTo": eff_to,
                    "SellingPrice": sp,
                    "UnitCost": uc,
                }
                self.price_histories.append(ph)
                self.price_by_product[pid].append(ph)

    def _generate_suppliers(self):
        for spec in SUPPLIER_SPECS:
            sid, name, email, phone, city, state_ = spec
            row = {
                "SupplierID": sid,
                "SupplierName": name,
                "SupplierEmail": email,
                "SupplierPhoneNum": phone,
                "City": city,
                "State": state_,
            }
            self.suppliers.append(row)
            self.supplier_by_id[sid] = row

    def _name(self, gender: str, idx: int) -> str:
        first = self.rng.choice(FIRST_NAMES_FEMALE if gender == "FEMALE" else FIRST_NAMES_MALE)
        last = self.rng.choice(LAST_NAMES)
        return f"{first} {last}"

    def _generate_customers(self):
        # 2,500 initial + 200 new customers in 2026.
        total_initial = 2500
        total_new = 200
        states = ["Kuala Lumpur", "Selangor", "Johor", "Penang", "Sabah", "Melaka", "Perak"]
        tier_choices = ["NON_MEMBER", "SILVER", "GOLD", "PLATINUM"]
        tier_weights = [0.48, 0.32, 0.15, 0.05]

        for i in range(1, total_initial + total_new + 1):
            cid = f"C{i:05d}"
            gender = self.rng.choices(["MALE", "FEMALE", "OTHER"], [0.49, 0.50, 0.01])[0]
            if gender == "OTHER":
                name = f"Alex {self.rng.choice(LAST_NAMES)}"
            else:
                name = self._name(gender, i)
            dob = random_date(self.rng, date(1950, 1, 1), date(2005, 12, 31))
            if i <= total_initial:
                # Most users pre-exist or join early in the warehouse period;
                # some join later so registration cohorts remain analyzable.
                if self.rng.random() < 0.78:
                    reg = random_date(self.rng, date(2017, 1, 1), date(2020, 12, 31))
                else:
                    reg = random_date(self.rng, date(2021, 1, 1), date(2025, 12, 20))
                tier = self.rng.choices(tier_choices, tier_weights)[0]
                join = None if tier == "NON_MEMBER" else random_date(self.rng, reg, min(reg + timedelta(days=365), INITIAL_CUTOFF))
                batch = "INITIAL"
            else:
                reg = random_date(self.rng, date(2026, 1, 1), date(2026, 4, 30))
                tier = self.rng.choices(tier_choices, [0.58, 0.30, 0.10, 0.02])[0]
                join = None if tier == "NON_MEMBER" else random_date(self.rng, reg, min(reg + timedelta(days=60), DATA_END))
                batch = "SUBSEQUENT"
            row = {
                "CustomerID": cid,
                "CustomerName": name,
                "Gender": gender,
                "DateOfBirth": dob,
                "RegisteredDate": reg,
                "MembershipTier": tier,
                "MembershipJoinDate": join,
                "Batch": batch,
            }
            self.customers.append(row)
            self.customer_by_id[cid] = row

        # SCD2-driving membership upgrades in the subsequent batch.
        nonmembers = [c for c in self.customers[:total_initial] if c["MembershipTier"] == "NON_MEMBER"]
        silvers = [c for c in self.customers[:total_initial] if c["MembershipTier"] == "SILVER"]
        golds = [c for c in self.customers[:total_initial] if c["MembershipTier"] == "GOLD"]
        self.rng.shuffle(nonmembers); self.rng.shuffle(silvers); self.rng.shuffle(golds)
        changes = []
        for c in nonmembers[:60]:
            changes.append((c, "SILVER", date(2026, 1, 5)))
        for c in silvers[:50]:
            changes.append((c, "GOLD", date(2026, 1, 5)))
        for c in golds[:20]:
            changes.append((c, "PLATINUM", date(2026, 1, 5)))
        for c, new_tier, change_date in changes:
            self.customer_upgrades.append({
                "CustomerID": c["CustomerID"],
                "OldTier": c["MembershipTier"],
                "NewTier": new_tier,
                "ChangeDate": change_date,
                "NewMembershipJoinDate": change_date if c["MembershipTier"] == "NON_MEMBER" else c["MembershipJoinDate"],
            })

    def _generate_staff(self):
        idx = 0
        for b in self.branches:
            opening = b["OpeningDate"]
            # Newer branch has fewer staff initially.
            counts = [("MANAGER", 2), ("CASHIER", 5 if b["BranchID"] != "B006" else 4), ("STOCK_STAFF", 3), ("ADMIN", 1)]
            for role, count in counts:
                for role_idx in range(count):
                    idx += 1
                    sid = f"S{idx:03d}"
                    gender = self.rng.choice(["MALE", "FEMALE"])
                    name = self._name(gender, idx)
                    hire_start = max(opening, date(2019, 1, 1))
                    hire_end = min(INITIAL_CUTOFF, max(hire_start, date(2025, 10, 1)))
                    # Ensure each role has at least one employee available from branch opening.
                    if role_idx == 0:
                        hire = opening
                    else:
                        hire = random_date(self.rng, hire_start, hire_end)
                    local = name.lower().replace(" ", ".").replace("'", "")
                    email = f"{local}.{sid.lower()}@freshmart.example"
                    phone = f"+60{self.rng.randint(10,19)}-{self.rng.randint(1000000,9999999)}"
                    row = {
                        "StaffID": sid,
                        "StaffName": name,
                        "StaffEmail": email,
                        "StaffPhoneNum": phone,
                        "Role": role,
                        "HireDate": hire,
                        "ResignedDate": None,
                        "BranchID": b["BranchID"],
                        "Batch": "INITIAL",
                    }
                    self.staffs.append(row)
                    self.staff_by_id[sid] = row

        # Add five new staff in 2026, mainly to the growing/newer branch.
        for branch_id, role in [("B006", "CASHIER"), ("B006", "STOCK_STAFF"), ("B002", "CASHIER"), ("B004", "CASHIER"), ("B005", "ADMIN")]:
            idx += 1
            sid = f"S{idx:03d}"
            gender = self.rng.choice(["MALE", "FEMALE"])
            name = self._name(gender, idx)
            hire = random_date(self.rng, date(2026, 1, 2), date(2026, 2, 15))
            local = name.lower().replace(" ", ".")
            row = {
                "StaffID": sid,
                "StaffName": name,
                "StaffEmail": f"{local}.{sid.lower()}@freshmart.example",
                "StaffPhoneNum": f"+60{self.rng.randint(10,19)}-{self.rng.randint(1000000,9999999)}",
                "Role": role,
                "HireDate": hire,
                "ResignedDate": None,
                "BranchID": branch_id,
                "Batch": "SUBSEQUENT",
            }
            self.staffs.append(row)
            self.staff_by_id[sid] = row

        # Select three SCD2-driving changes effective from 2026-01-01.
        cashiers_b1 = [s for s in self.staffs if s["Batch"] == "INITIAL" and s["BranchID"] == "B001" and s["Role"] == "CASHIER"]
        cashiers_b3 = [s for s in self.staffs if s["Batch"] == "INITIAL" and s["BranchID"] == "B003" and s["Role"] == "CASHIER"]
        stock_b2 = [s for s in self.staffs if s["Batch"] == "INITIAL" and s["BranchID"] == "B002" and s["Role"] == "STOCK_STAFF"]
        change_specs = [
            (cashiers_b1[0], "MANAGER", "B001"),
            (cashiers_b3[0], "CASHIER", "B006"),
            (stock_b2[0], "ADMIN", "B002"),
        ]
        for s, new_role, new_branch in change_specs:
            self.staff_changes.append({
                "StaffID": s["StaffID"],
                "OldRole": s["Role"],
                "OldBranchID": s["BranchID"],
                "NewRole": new_role,
                "NewBranchID": new_branch,
                "ChangeDate": date(2026, 1, 1),
            })

        # Strong-performer tags used only in order assignment weights.
        self.strong_staff_ids = set()
        for bid in ["B001", "B002", "B004"]:
            cands = [s for s in self.staffs if s["Batch"] == "INITIAL" and s["BranchID"] == bid and s["Role"] == "CASHIER"]
            if cands:
                self.strong_staff_ids.add(cands[-1]["StaffID"])
        # One staff improves after a training period.
        b5_cash = [s for s in self.staffs if s["Batch"] == "INITIAL" and s["BranchID"] == "B005" and s["Role"] == "CASHIER"]
        self.training_staff_id = b5_cash[0]["StaffID"] if b5_cash else None

    def _generate_promotions(self):
        promo_defs = [
            # id, name, type, discount, start, end, channel, budget, product IDs, intended lift
            ("PR001", "Mid-Year Value Boost A", "PERCENTAGE", 8, date(2024, 6, 1), date(2024, 6, 30), "ALL", 12000, ["P019", "P020", "P021", "P023", "P031", "P043"], 1.26),
            ("PR002", "Year-End Deep Discount B", "PERCENTAGE", 20, date(2024, 11, 15), date(2024, 12, 15), "ALL", 18000, ["P011", "P019", "P020", "P021", "P045"], 1.32),
            ("PR003", "March Awareness Campaign C", "FIXED_AMOUNT", 3, date(2025, 3, 1), date(2025, 3, 31), "IN_STORE", 30000, ["P008", "P015", "P029", "P032"], 1.08),
            ("PR004", "Member Appreciation", "MEMBER_SPECIAL", 12, date(2025, 8, 1), date(2025, 8, 31), "ALL", 10000, ["P009", "P016", "P023", "P031", "P043"], 1.24),
            ("PR005", "Digital New Year", "PERCENTAGE", 10, date(2026, 2, 1), date(2026, 2, 28), "ONLINE", 14000, ["P008", "P012", "P020", "P032", "P047", "P048"], 1.25),
            ("PR006", "Festive Essentials 2023", "PERCENTAGE", 6, date(2023, 4, 5), date(2023, 4, 25), "ALL", 9000, ["P001", "P005", "P006", "P013", "P018"], 1.20),
            ("PR007", "Holiday Pantry 2025", "BUNDLE", 0, date(2025, 11, 20), date(2025, 12, 20), "ALL", 11000, ["P001", "P006", "P007", "P011", "P021"], 1.22),
        ]
        for d in promo_defs:
            pid, name, typ, disc, start, end, channel, budget, products, lift = d
            row = {
                "PromotionID": pid,
                "PromotionName": name,
                "PromotionType": typ,
                "DiscountValue": money(disc),
                "StartDate": start,
                "EndDate": end,
                "CampaignChannel": channel,
                "BudgetAmount": money(budget),
                "Lift": lift,
            }
            self.promotions.append(row)
            self.promo_by_id[pid] = row
            for product_id in products:
                self.promotion_products.append({"PromotionID": pid, "ProductID": product_id})
        self.promo_product_set = {(r["PromotionID"], r["ProductID"]) for r in self.promotion_products}

    def _build_customer_pools(self):
        upgrades = {x["CustomerID"]: x for x in self.customer_upgrades}
        tier_weight = {"NON_MEMBER": 0.65, "SILVER": 1.00, "GOLD": 1.22, "PLATINUM": 1.38}
        for year in range(DATA_START.year, DATA_END.year + 1):
            items, weights = [], []
            ref = date(year, 7, 1) if year < 2026 else date(2026, 3, 1)
            for c in self.customers:
                if c["RegisteredDate"] > ref:
                    continue
                tier = c["MembershipTier"]
                if year == 2026 and c["CustomerID"] in upgrades:
                    tier = upgrades[c["CustomerID"]]["NewTier"]
                tenure_years = max(0.0, (ref - c["RegisteredDate"]).days / 365.25)
                w = tier_weight[tier] * (1.0 + min(0.24, tenure_years * 0.03))
                items.append(c["CustomerID"])
                weights.append(w)
            self.customer_pools[year] = WeightedPool(items, weights)

    # ------------------------------
    # Price / behavioural helpers
    # ------------------------------

    def price_on(self, product_id: str, d: date) -> tuple[Decimal, Decimal]:
        versions = self.price_by_product[product_id]
        valid = [v for v in versions if v["EffectiveFrom"] <= d and (v["EffectiveTo"] is None or d <= v["EffectiveTo"])]
        if not valid:
            raise RuntimeError(f"No price for {product_id} on {d}")
        v = valid[-1]
        return v["SellingPrice"], v["UnitCost"]

    def tier_on(self, customer_id: str, d: date) -> str:
        c = self.customer_by_id[customer_id]
        for ch in self.customer_upgrades:
            if ch["CustomerID"] == customer_id and d >= ch["ChangeDate"]:
                return ch["NewTier"]
        return c["MembershipTier"]

    def staff_state_on(self, staff_id: str, d: date) -> tuple[str, str]:
        s = self.staff_by_id[staff_id]
        for ch in self.staff_changes:
            if ch["StaffID"] == staff_id and d >= ch["ChangeDate"]:
                return ch["NewRole"], ch["NewBranchID"]
        return s["Role"], s["BranchID"]

    def branch_weight(self, b: dict, d: date) -> float:
        if d < b["OpeningDate"]:
            return 0.0
        if b["ClosingDate"] and d > b["ClosingDate"]:
            return 0.0
        years = d.year - DATA_START.year
        if b["BranchID"] == "B006":
            if d.year < 2024:
                return 0.0
            years = d.year - 2024
        return b["BaseDemand"] * (b["Growth"] ** max(0, years))

    def date_weight(self, d: date) -> float:
        w = 1.0
        if d.weekday() >= 5:
            w *= 1.20
        if d.month in (11, 12):
            w *= 1.27
        if d.month in (6, 7):
            w *= 1.15
        # Hari Raya shopping-season windows across the full study period.
        festive = [
            (date(2020, 5, 14), date(2020, 6, 1)),
            (date(2021, 5, 3), date(2021, 5, 21)),
            (date(2022, 4, 22), date(2022, 5, 10)),
            (date(2023, 4, 12), date(2023, 4, 30)),
            (date(2024, 3, 31), date(2024, 4, 18)),
            (date(2025, 3, 21), date(2025, 4, 8)),
            (date(2026, 3, 10), date(2026, 3, 28)),
        ]
        if any(a <= d <= b for a, b in festive):
            w *= 1.24
        # Deliberately weak periods.
        if date(2023, 9, 1) <= d <= date(2023, 9, 30):
            w *= 0.88
        if date(2024, 2, 15) <= d <= date(2024, 3, 10):
            w *= 0.90
        # Short post-promotion dip.
        for p in self.promotions:
            if p["EndDate"] < d <= p["EndDate"] + timedelta(days=7):
                w *= 0.93
        return w

    def product_demand_multiplier(self, product_id: str, d: date) -> float:
        if product_id == "P001" and d >= date(2024, 7, 1):
            return 0.97  # necessity: small response
        if product_id == "P014" and d >= date(2024, 7, 1):
            return 0.84  # elastic: stronger response
        return 1.0

    def active_promotion_for(self, product_id: str, d: date, channel: str, tier: str) -> dict | None:
        candidates = []
        for p in self.promotions:
            if not (p["StartDate"] <= d <= p["EndDate"]):
                continue
            if (p["PromotionID"], product_id) not in self.promo_product_set:
                continue
            if p["CampaignChannel"] == "ONLINE" and channel not in {"WEB", "MOBILE_APP"}:
                continue
            if p["CampaignChannel"] == "IN_STORE" and channel != "IN_STORE":
                continue
            if p["PromotionType"] == "MEMBER_SPECIAL" and tier not in {"GOLD", "PLATINUM"}:
                continue
            candidates.append(p)
        return candidates[0] if candidates else None

    def promotion_discount(self, promo: dict | None, gross: Decimal, qty: int, tier: str) -> Decimal:
        if not promo:
            return money(0)
        typ = promo["PromotionType"]
        val = promo["DiscountValue"]
        if typ == "PERCENTAGE":
            return min(gross, money(gross * val / Decimal("100")))
        if typ == "FIXED_AMOUNT":
            return min(gross, money(val))
        if typ == "BUNDLE":
            return min(gross, money(gross * Decimal("0.08"))) if qty >= 2 else money(0)
        if typ == "MEMBER_SPECIAL":
            pct = Decimal("0.12") if tier in {"GOLD", "PLATINUM"} else Decimal("0")
            return min(gross, money(gross * pct))
        return money(0)

    # ------------------------------
    # Procurement and supply
    # ------------------------------

    def generate_procurement_and_opening_stock(self):
        # Opening stock for every branch/product combination that is active.
        for b in self.branches:
            for p in self.products:
                stocked_from = max(DATA_START, b["OpeningDate"], p["LaunchDate"])
                if stocked_from > DATA_END:
                    continue
                base_qty = int(round(18 + 22 * p["Popularity"] * b["BaseDemand"] / 1.2))
                qty = max(12, int(base_qty * self.rng.uniform(0.85, 1.15)))
                # Tight opening stock for the deliberate B006/P001 replenishment-risk scenario.
                if b["BranchID"] == "B006" and p["ProductID"] == "P001":
                    qty = 18
                dt = datetime.combine(stocked_from, time(8, 0))
                mid = self.new_id("IM", 8)
                self.inventory_movements.append({
                    "InventoryMovementID": mid,
                    "BranchID": b["BranchID"],
                    "ProductID": p["ProductID"],
                    "MovementDateTime": dt,
                    "MovementType": "RECEIPT",
                    "Quantity": qty,
                    "Source": "OPENING",
                })
                self._supply_events.append((dt, b["BranchID"], p["ProductID"], qty))

        # One purchase order per branch each week; supplier/product mix varies.
        current = DATA_START
        while current <= DATA_END:
            for b in self.branches:
                if current < b["OpeningDate"] or (b["ClosingDate"] and current > b["ClosingDate"]):
                    continue
                # Reduce procurement frequency in the plateau branch; improve 2026 replenishment.
                if b["BranchID"] == "B003" and self.rng.random() < 0.08:
                    continue
                po_date = current + timedelta(days=self.rng.randint(0, 2))
                if po_date > DATA_END:
                    continue
                if po_date.year == 2025 and po_date.month == 12 and po_date.day > 20:
                    continue  # keep initial/subsequent boundary clean

                supplier_id = self.choose_supplier(po_date)
                supplier = self.supplier_by_id[supplier_id]
                candidate_products = [
                    p for p in self.products
                    if p["CategoryID"] in SUPPLIER_CATEGORY_MAP[supplier_id]
                    and p["LaunchDate"] <= po_date
                ]
                if not candidate_products:
                    continue
                item_count = min(len(candidate_products), self.rng.randint(4, 8))
                weights = [p["Popularity"] for p in candidate_products]
                picked = []
                pool = list(zip(candidate_products, weights))
                while len(picked) < item_count and pool:
                    items, ws = zip(*pool)
                    chosen = self.rng.choices(items, ws, k=1)[0]
                    picked.append(chosen)
                    pool = [(p, w) for p, w in pool if p["ProductID"] != chosen["ProductID"]]

                expected_lead, actual_lead, fill_rate, cost_factor = self.supplier_performance(supplier_id, po_date)
                expected = po_date + timedelta(days=expected_lead)
                received = po_date + timedelta(days=actual_lead)

                # Deliberate replenishment failures for Reports 6 and 11.
                if b["BranchID"] == "B006" and date(2024, 11, 20) <= po_date <= date(2024, 12, 20):
                    if any(p["ProductID"] == "P001" for p in picked):
                        received = max(received, date(2024, 12, 28))
                        fill_rate = min(fill_rate, 0.78)
                if b["BranchID"] == "B003" and date(2025, 5, 25) <= po_date <= date(2025, 6, 15):
                    if any(p["ProductID"] == "P014" for p in picked):
                        received = max(received, po_date + timedelta(days=10))
                        fill_rate = min(fill_rate, 0.82)

                # Small cancelled share.
                cancelled = self.rng.random() < 0.012
                po_id = self.new_id("PO", 7)
                item_rows = []
                total = money(0)
                any_partial = False
                for p in picked:
                    _, standard_cost = self.price_on(p["ProductID"], po_date)
                    unit_cost = money(standard_cost * Decimal(str(cost_factor * self.rng.uniform(0.98, 1.02))))
                    # Typical 1-3 week demand cover; stronger 2026 replenishment timing.
                    scale = 20.0 if po_date.year < 2026 else 22.0
                    qty_ordered = max(4, int(round(scale * p["Popularity"] * self.rng.uniform(0.75, 1.35))))
                    # Keep two targeted branch/product combinations tighter so delayed receipts can create real stockout windows.
                    if b["BranchID"] == "B006" and p["ProductID"] == "P001" and po_date.year == 2024:
                        qty_ordered = max(4, int(round(qty_ordered * 0.17)))
                    if b["BranchID"] == "B003" and p["ProductID"] == "P014" and date(2025, 4, 1) <= po_date <= date(2025, 6, 30):
                        qty_ordered = max(4, int(round(qty_ordered * 0.50)))
                    if cancelled:
                        qty_received = 0
                    else:
                        realized_fill = clamp(self.rng.gauss(fill_rate, 0.035), 0.55, 1.0)
                        qty_received = min(qty_ordered, max(0, int(round(qty_ordered * realized_fill))))
                    if qty_received < qty_ordered:
                        any_partial = True
                    line_total = money(unit_cost * qty_ordered)
                    total += line_total
                    item_rows.append({
                        "PurchaseOrderID": po_id,
                        "ProductID": p["ProductID"],
                        "QuantityOrdered": qty_ordered,
                        "QuantityReceived": qty_received,
                        "UnitPurchaseCost": unit_cost,
                        "LineTotal": line_total,
                    })

                if cancelled:
                    status = "CANCELLED"
                    received_date = None
                else:
                    status = "PARTIAL" if any_partial else "RECEIVED"
                    received_date = received

                # Procurement handled by stock/admin staff currently assigned to branch.
                staff_id = self.choose_procurement_staff(b["BranchID"], po_date)
                po = {
                    "PurchaseOrderID": po_id,
                    "OrderDate": po_date,
                    "ExpectedDeliveryDate": expected,
                    "ReceivedDate": received_date,
                    "Status": status,
                    "SupplierID": supplier_id,
                    "BranchID": b["BranchID"],
                    "StaffID": staff_id,
                    "TotalAmount": money(total),
                }
                self.purchase_orders.append(po)
                self.purchase_order_items.extend(item_rows)

                if received_date:
                    for item in item_rows:
                        if item["QuantityReceived"] <= 0:
                            continue
                        dt = datetime.combine(received_date, time(8, 30))
                        mid = self.new_id("IM", 8)
                        self.inventory_movements.append({
                            "InventoryMovementID": mid,
                            "BranchID": b["BranchID"],
                            "ProductID": item["ProductID"],
                            "MovementDateTime": dt,
                            "MovementType": "RECEIPT",
                            "Quantity": item["QuantityReceived"],
                            "Source": po_id,
                        })
                        self._supply_events.append((dt, b["BranchID"], item["ProductID"], item["QuantityReceived"]))
            current += timedelta(days=7)

        # Guaranteed delayed replenishment case for Report 11: B006/P001.
        # The order is placed before the year-end peak, expected in 3 days,
        # but SUP03 delivers on 2024-12-31 after a temporary stockout window.
        special_po_id = self.new_id("PO", 7)
        special_order_date = date(2024, 12, 20)
        special_received = date(2024, 12, 31)
        _, standard_cost = self.price_on("P001", special_order_date)
        special_unit_cost = money(standard_cost * Decimal("1.10"))
        special_qty = 30
        special_total = money(special_unit_cost * special_qty)
        special_staff = self.choose_procurement_staff("B006", special_order_date)
        self.purchase_orders.append({
            "PurchaseOrderID": special_po_id,
            "OrderDate": special_order_date,
            "ExpectedDeliveryDate": date(2024, 12, 23),
            "ReceivedDate": special_received,
            "Status": "RECEIVED",
            "SupplierID": "SUP03",
            "BranchID": "B006",
            "StaffID": special_staff,
            "TotalAmount": special_total,
        })
        self.purchase_order_items.append({
            "PurchaseOrderID": special_po_id,
            "ProductID": "P001",
            "QuantityOrdered": special_qty,
            "QuantityReceived": special_qty,
            "UnitPurchaseCost": special_unit_cost,
            "LineTotal": special_total,
        })
        special_dt = datetime.combine(special_received, time(8, 30))
        special_mid = self.new_id("IM", 8)
        self.inventory_movements.append({
            "InventoryMovementID": special_mid,
            "BranchID": "B006",
            "ProductID": "P001",
            "MovementDateTime": special_dt,
            "MovementType": "RECEIPT",
            "Quantity": special_qty,
            "Source": special_po_id,
        })
        self._supply_events.append((special_dt, "B006", "P001", special_qty))

        self._supply_events.sort(key=lambda x: x[0])

    def choose_supplier(self, d: date) -> str:
        ids = [s["SupplierID"] for s in self.suppliers]
        weights = [1.25, 1.15, 1.0, 0.90, 0.85, 0.90, 0.80, 0.85]
        if d.year >= 2025:
            # Shift volume toward better performers after poor-period observation.
            weights = [1.45, 1.35, 0.72, 1.05, 0.92, 0.95, 0.86, 0.90]
        return self.rng.choices(ids, weights, k=1)[0]

    def supplier_performance(self, sid: str, d: date) -> tuple[int, int, float, float]:
        if sid == "SUP01":
            return 3, self.rng.choice([2, 3, 3, 4]), 0.97, 0.98
        if sid == "SUP02":
            return 3, self.rng.choice([2, 2, 3]), 0.995, 1.03
        if sid == "SUP03":
            if date(2024, 10, 1) <= d <= date(2025, 1, 31):
                return 5, self.rng.randint(8, 12), 0.82, 1.10
            return 5, self.rng.randint(4, 6), 0.93, 1.01
        if sid == "SUP04":
            if d < date(2024, 7, 1):
                return 5, self.rng.randint(5, 7), 0.88, 1.00
            return 4, self.rng.randint(3, 4), 0.97, 0.995
        if sid == "SUP05":
            return 5, self.rng.randint(4, 6), 0.95, 1.02
        if sid == "SUP06":
            return 4, self.rng.randint(3, 5), 0.96, 1.00
        if sid == "SUP07":
            return 4, self.rng.randint(3, 5), 0.97, 1.01
        return 4, self.rng.randint(3, 5), 0.96, 1.00

    def choose_procurement_staff(self, branch_id: str, d: date) -> str:
        candidates = []
        for s in self.staffs:
            if s["HireDate"] > d or (s["ResignedDate"] and s["ResignedDate"] < d):
                continue
            role, branch = self.staff_state_on(s["StaffID"], d)
            if branch == branch_id and role in {"MANAGER", "STOCK_STAFF", "ADMIN"}:
                candidates.append(s)
        if not candidates:
            # This should not happen with generated staffing, but keep deterministic fallback.
            candidates = [s for s in self.staffs if self.staff_state_on(s["StaffID"], d)[1] == branch_id and s["HireDate"] <= d]
        return self.rng.choice(candidates)["StaffID"]

    # ------------------------------
    # Orders and sales
    # ------------------------------

    def allocate_initial_year_counts(self) -> dict[int, int]:
        # 6%-10% long-run annual growth; normalize to the SAME requested
        # historical-order total while spreading it across 2020-2025.
        years = list(range(DATA_START.year, INITIAL_CUTOFF.year + 1))
        raw = {
            year: 1.07 ** (year - DATA_START.year)
            for year in years
        }
        total_raw = sum(raw.values())
        counts = {
            year: int(round(self.initial_orders_target * weight / total_raw))
            for year, weight in raw.items()
        }
        diff = self.initial_orders_target - sum(counts.values())
        counts[INITIAL_CUTOFF.year] += diff
        return counts

    def sample_order_dates(self) -> list[date]:
        dates: list[date] = []
        counts = self.allocate_initial_year_counts()
        for year, count in counts.items():
            days = list(daterange(date(year, 1, 1), date(year, 12, 31)))
            weights = [self.date_weight(d) for d in days]
            dates.extend(self.rng.choices(days, weights=weights, k=count))
        sub_days = list(daterange(SUBSEQUENT_START, DATA_END))
        sub_weights = [self.date_weight(d) for d in sub_days]
        dates.extend(self.rng.choices(sub_days, weights=sub_weights, k=self.subsequent_orders_target))
        dates.sort()
        return dates

    def _apply_supply_until(self, dt: datetime):
        while self._supply_idx < len(self._supply_events) and self._supply_events[self._supply_idx][0] <= dt:
            _, bid, pid, qty = self._supply_events[self._supply_idx]
            self._stock_for_sale[(bid, pid)] += qty
            self._supply_idx += 1

    def choose_branch(self, d: date) -> str:
        active = []
        weights = []
        for b in self.branches:
            w = self.branch_weight(b, d)
            if w > 0:
                active.append(b["BranchID"])
                weights.append(w)
        return self.rng.choices(active, weights, k=1)[0]

    def choose_customer(self, d: date) -> dict:
        pool = self.customer_pools[d.year]
        for _ in range(50):
            cid = pool.choice(self.rng)
            c = self.customer_by_id[cid]
            if c["RegisteredDate"] <= d:
                return c
        candidates = [c for c in self.customers if c["RegisteredDate"] <= d]
        return self.rng.choice(candidates)

    def customer_age(self, c: dict, d: date) -> int:
        return d.year - c["DateOfBirth"].year - ((d.month, d.day) < (c["DateOfBirth"].month, c["DateOfBirth"].day))

    def choose_channel(self, c: dict, d: date) -> str:
        age = self.customer_age(c, d)
        # Digital adoption increases steadily; mobile grows fastest later.
        if d.year == 2020:
            probs = [0.86, 0.12, 0.02]
        elif d.year == 2021:
            probs = [0.82, 0.14, 0.04]
        elif d.year == 2022:
            probs = [0.78, 0.17, 0.05]
        elif d.year == 2023:
            probs = [0.73, 0.19, 0.08]
        elif d.year == 2024:
            probs = [0.67, 0.20, 0.13]
        elif d.year == 2025:
            probs = [0.60, 0.21, 0.19]
        else:
            probs = [0.52, 0.22, 0.26]
        if age < 35:
            probs = [probs[0] * 0.78, probs[1] * 1.10, probs[2] * 1.35]
        elif age >= 60:
            probs = [probs[0] * 1.25, probs[1] * 0.82, probs[2] * 0.58]
        return self.rng.choices(["IN_STORE", "WEB", "MOBILE_APP"], probs, k=1)[0]

    def choose_fulfilment(self, channel: str, d: date) -> str:
        if channel == "IN_STORE":
            return "WALK_IN"
        pickup_share = 0.58 if d.year <= 2023 else 0.66
        return "PICKUP" if self.rng.random() < pickup_share else "DELIVERY"

    def choose_sales_staff(self, branch_id: str, d: date, channel: str) -> str | None:
        if channel != "IN_STORE":
            return None
        candidates, weights = [], []
        for s in self.staffs:
            if s["HireDate"] > d or (s["ResignedDate"] and s["ResignedDate"] < d):
                continue
            role, branch = self.staff_state_on(s["StaffID"], d)
            if branch != branch_id or role != "CASHIER":
                continue
            tenure_months = max(0, (d.year - s["HireDate"].year) * 12 + d.month - s["HireDate"].month)
            w = 0.65 if tenure_months == 0 else 0.80 if tenure_months == 1 else 0.92 if tenure_months == 2 else 1.0
            if s["StaffID"] in self.strong_staff_ids:
                w *= 1.16
            if s["StaffID"] == self.training_staff_id and d >= date(2024, 8, 1):
                w *= 1.18
            candidates.append(s["StaffID"])
            weights.append(w)
        if not candidates:
            return None
        return self.rng.choices(candidates, weights, k=1)[0]

    def branch_category_bias(self, branch_id: str, category_id: str) -> float:
        # Branch-specific preferences create category mix differences.
        boosts = {
            "B001": {"CAT02": 1.15, "CAT04": 1.18, "CAT06": 1.15},
            "B002": {"CAT03": 1.12, "CAT05": 1.10},
            "B003": {"CAT01": 1.18, "CAT05": 1.08},
            "B004": {"CAT01": 1.12, "CAT07": 1.15},
            "B005": {"CAT02": 1.10, "CAT07": 1.16},
            "B006": {"CAT01": 1.20, "CAT08": 1.15},
            "B007": {"CAT03": 1.12, "CAT04": 1.12},
        }
        return boosts.get(branch_id, {}).get(category_id, 1.0)

    def choose_product(self, branch_id: str, d: date, channel: str, tier: str, exclude: set[str], require_stock: bool) -> dict | None:
        candidates, weights = [], []
        for p in self.products:
            pid = p["ProductID"]
            if pid in exclude or p["LaunchDate"] > d or (p["DiscontinuedDate"] and d > p["DiscontinuedDate"]):
                continue
            if require_stock and self._stock_for_sale[(branch_id, pid)] <= 0:
                continue
            w = p["Popularity"] * self.branch_category_bias(branch_id, p["CategoryID"]) * self.product_demand_multiplier(pid, d)
            promo = self.active_promotion_for(pid, d, channel, tier)
            if promo:
                w *= promo["Lift"]
            # Higher tier customers buy somewhat more discretionary/premium categories.
            if tier in {"GOLD", "PLATINUM"} and p["CategoryID"] in {"CAT04", "CAT06", "CAT08"}:
                w *= 1.18
            if tier == "NON_MEMBER" and p["CategoryID"] == "CAT01":
                w *= 1.10
            candidates.append(p)
            weights.append(w)
        if not candidates:
            return None
        return self.rng.choices(candidates, weights, k=1)[0]

    def order_time(self, d: date, channel: str) -> datetime:
        if channel == "IN_STORE":
            hour = self.rng.randint(9, 20)
        else:
            hour = self.rng.randint(7, 22)
        return datetime.combine(d, time(hour, self.rng.randint(0, 59), self.rng.randint(0, 59)))

    def generate_orders(self):
        dates = self.sample_order_dates()
        order_counter = 0
        for d in dates:
            branch_id = self.choose_branch(d)
            customer = self.choose_customer(d)
            tier = self.tier_on(customer["CustomerID"], d)
            channel = self.choose_channel(customer, d)
            fulfil = self.choose_fulfilment(channel, d)
            dt = self.order_time(d, channel)
            self._apply_supply_until(dt)

            status = self.rng.choices(
                ["COMPLETED", "CANCELLED", "PROCESSING", "PENDING"],
                [0.958, 0.020, 0.014, 0.008],
                k=1,
            )[0]
            staff_id = self.choose_sales_staff(branch_id, d, channel)

            tier_item_ranges = {
                "NON_MEMBER": (1, 3),
                "SILVER": (1, 4),
                "GOLD": (2, 5),
                "PLATINUM": (2, 6),
            }
            lo, hi = tier_item_ranges[tier]
            intended_lines = self.rng.randint(lo, hi)
            order_id = self.new_id("O", 8)
            lines = []
            used: set[str] = set()

            for _ in range(intended_lines):
                p = self.choose_product(branch_id, d, channel, tier, used, require_stock=(status == "COMPLETED"))
                if p is None:
                    break
                pid = p["ProductID"]
                used.add(pid)
                sell_price, unit_cost = self.price_on(pid, d)
                qty = 1
                if p["CategoryID"] in {"CAT01", "CAT02"} and self.rng.random() < 0.30:
                    qty = 2
                if tier in {"GOLD", "PLATINUM"} and self.rng.random() < 0.18:
                    qty += 1
                if status == "COMPLETED":
                    qty = min(qty, self._stock_for_sale[(branch_id, pid)])
                    if qty <= 0:
                        continue
                promo = self.active_promotion_for(pid, d, channel, tier)
                gross = money(sell_price * qty)
                discount = self.promotion_discount(promo, gross, qty, tier)
                net = money(gross - discount)
                item_id = self.new_id("OI", 9)
                line = {
                    "OrderItemID": item_id,
                    "OrderID": order_id,
                    "ProductID": pid,
                    "PromotionID": promo["PromotionID"] if promo else None,
                    "Quantity": qty,
                    "UnitSellingPrice": sell_price,
                    "UnitCost": unit_cost,
                    "DiscountAmount": discount,
                    "GrossAmount": gross,
                    "NetAmount": net,
                }
                lines.append(line)
                if status == "COMPLETED":
                    self._stock_for_sale[(branch_id, pid)] -= qty
                    mid = self.new_id("IM", 8)
                    self.inventory_movements.append({
                        "InventoryMovementID": mid,
                        "BranchID": branch_id,
                        "ProductID": pid,
                        "MovementDateTime": dt,
                        "MovementType": "SALE",
                        "Quantity": qty,
                        "Source": item_id,
                    })

            # If a completed order could not find stock, convert to CANCELLED and add one non-stock-reserving line.
            if not lines:
                status = "CANCELLED"
                p = self.choose_product(branch_id, d, channel, tier, set(), require_stock=False)
                sell_price, unit_cost = self.price_on(p["ProductID"], d)
                qty = 1
                promo = self.active_promotion_for(p["ProductID"], d, channel, tier)
                gross = money(sell_price * qty)
                discount = self.promotion_discount(promo, gross, qty, tier)
                net = money(gross - discount)
                lines = [{
                    "OrderItemID": self.new_id("OI", 9),
                    "OrderID": order_id,
                    "ProductID": p["ProductID"],
                    "PromotionID": promo["PromotionID"] if promo else None,
                    "Quantity": qty,
                    "UnitSellingPrice": sell_price,
                    "UnitCost": unit_cost,
                    "DiscountAmount": discount,
                    "GrossAmount": gross,
                    "NetAmount": net,
                }]

            subtotal = money(sum((x["GrossAmount"] for x in lines), Decimal("0")))
            order_discount = money(sum((x["DiscountAmount"] for x in lines), Decimal("0")))
            grand = money(sum((x["NetAmount"] for x in lines), Decimal("0")))
            order = {
                "OrderID": order_id,
                "OrderDateTime": dt,
                "CustomerID": customer["CustomerID"],
                "BranchID": branch_id,
                "StaffID": staff_id,
                "SalesChannel": channel,
                "FulfillmentType": fulfil,
                "OrderStatus": status,
                "SubtotalAmount": subtotal,
                "OrderDiscountAmount": order_discount,
                "GrandTotal": grand,
            }
            self.orders.append(order)
            self.order_items.extend(lines)
            order_counter += 1

        if order_counter != self.initial_orders_target + self.subsequent_orders_target:
            raise RuntimeError("Order count generation mismatch")

    # ------------------------------
    # Ratings and returns
    # ------------------------------

    def is_quality_incident(self, product_id: str, d: date) -> bool:
        return (
            product_id == "P040" and date(2025, 2, 1) <= d <= date(2025, 3, 31)
        ) or (
            product_id == "P019" and date(2024, 9, 1) <= d <= date(2024, 9, 30)
        )

    def generate_ratings_and_returns(self):
        order_by_id = {o["OrderID"]: o for o in self.orders}
        completed_items = [
            item for item in self.order_items if order_by_id[item["OrderID"]]["OrderStatus"] == "COMPLETED"
        ]

        # Ratings
        for item in completed_items:
            order = order_by_id[item["OrderID"]]
            d = order["OrderDateTime"].date()
            if self.rng.random() > 0.28:
                continue
            incident = self.is_quality_incident(item["ProductID"], d)
            if incident:
                score = self.rng.choices([1, 2, 3, 4, 5], [0.16, 0.24, 0.30, 0.22, 0.08])[0]
            else:
                score = self.rng.choices([1, 2, 3, 4, 5], [0.02, 0.03, 0.10, 0.40, 0.45])[0]
            rating_dt = order["OrderDateTime"] + timedelta(days=self.rng.randint(1, 12), hours=self.rng.randint(0, 12))
            self.ratings.append({
                "RatingID": self.new_id("RTG", 8),
                "OrderItemID": item["OrderItemID"],
                "RatingDateTime": rating_dt,
                "RatingScore": score,
            })

        # Candidate returns, grouped into one request per order.
        by_order: dict[str, list[dict]] = defaultdict(list)
        for item in completed_items:
            order = order_by_id[item["OrderID"]]
            p = self.product_by_id[item["ProductID"]]
            d = order["OrderDateTime"].date()
            prob = 0.010
            if p["CategoryID"] == "CAT07":
                prob = 0.024
            if self.is_quality_incident(item["ProductID"], d):
                prob = 0.080
            if self.rng.random() < prob:
                by_order[item["OrderID"]].append(item)

        for order_id, items in by_order.items():
            order = order_by_id[order_id]
            request_date = order["OrderDateTime"].date() + timedelta(days=self.rng.randint(1, 14))
            processed = self.rng.random() < 0.96
            resolution = self.rng.choices(["REFUND", "REPLACEMENT", "REJECTED"], [0.68, 0.22, 0.10])[0] if processed else None
            processed_date = request_date + timedelta(days=self.rng.randint(0, 5)) if processed else None
            return_id = self.new_id("R", 8)
            ret_staff = self.choose_return_staff(order["BranchID"], request_date)
            self.return_requests.append({
                "ReturnID": return_id,
                "OrderID": order_id,
                "RequestDate": request_date,
                "ProcessedDate": processed_date,
                "StaffID": ret_staff,
                "ResolutionType": resolution,
            })
            # Usually one item, occasionally two from the same order.
            self.rng.shuffle(items)
            for item in items[:2]:
                p = self.product_by_id[item["ProductID"]]
                incident = self.is_quality_incident(item["ProductID"], order["OrderDateTime"].date())
                if incident:
                    reason = self.rng.choices(
                        ["POOR_QUALITY", "DAMAGED", "EXPIRED", "WRONG_ITEM", "OTHER"],
                        [0.45, 0.30, 0.10, 0.08, 0.07], k=1
                    )[0]
                elif p["CategoryID"] == "CAT07":
                    reason = self.rng.choices(
                        ["EXPIRED", "POOR_QUALITY", "DAMAGED", "WRONG_ITEM", "OTHER"],
                        [0.35, 0.25, 0.18, 0.10, 0.12], k=1
                    )[0]
                else:
                    reason = self.rng.choices(
                        ["DAMAGED", "WRONG_ITEM", "POOR_QUALITY", "MISSING_PART", "OTHER"],
                        [0.28, 0.22, 0.20, 0.12, 0.18], k=1
                    )[0]
                qty_ret = self.rng.randint(1, item["Quantity"])
                if resolution == "REFUND":
                    unit_net = item["NetAmount"] / Decimal(item["Quantity"])
                    refund = money(unit_net * qty_ret)
                else:
                    refund = money(0)
                ri = {
                    "ReturnItemID": self.new_id("RI", 8),
                    "ReturnID": return_id,
                    "OrderItemID": item["OrderItemID"],
                    "ReturnReason": reason,
                    "QuantityReturned": qty_ret,
                    "RefundAmount": refund,
                }
                self.return_items.append(ri)

                # Only sellable returns go back into available inventory.
                if resolution in {"REFUND", "REPLACEMENT"} and reason in {"WRONG_ITEM", "OTHER"}:
                    dt = datetime.combine(processed_date or request_date, time(15, 0))
                    self.inventory_movements.append({
                        "InventoryMovementID": self.new_id("IM", 8),
                        "BranchID": order["BranchID"],
                        "ProductID": item["ProductID"],
                        "MovementDateTime": dt,
                        "MovementType": "RETURN_IN",
                        "Quantity": qty_ret,
                        "Source": ri["ReturnItemID"],
                    })

    def choose_return_staff(self, branch_id: str, d: date) -> str | None:
        candidates = []
        for s in self.staffs:
            if s["HireDate"] > d:
                continue
            role, branch = self.staff_state_on(s["StaffID"], d)
            if branch == branch_id and role in {"MANAGER", "CASHIER", "ADMIN"}:
                candidates.append(s["StaffID"])
        return self.rng.choice(candidates) if candidates else None

    # ------------------------------
    # Branch-product current state and dirty-data plan
    # ------------------------------

    def finalize_branch_products(self):
        signed = defaultdict(int)
        for m in self.inventory_movements:
            sign = 1 if m["MovementType"] in {"RECEIPT", "RETURN_IN"} else -1
            signed[(m["BranchID"], m["ProductID"])] += sign * m["Quantity"]
        for b in self.branches:
            for p in self.products:
                stocked_from = max(DATA_START, b["OpeningDate"], p["LaunchDate"])
                if stocked_from > DATA_END:
                    continue
                qoh = signed[(b["BranchID"], p["ProductID"])]
                if qoh < 0:
                    raise RuntimeError(f"Negative final inventory for {b['BranchID']}/{p['ProductID']}: {qoh}")
                reorder_level = max(4, int(round(5 + 4.5 * p["Popularity"])))
                reorder_qty = max(6, int(round(reorder_level * (1.8 if DATA_END.year >= 2026 else 1.6))))
                self.branch_products.append({
                    "BranchID": b["BranchID"],
                    "ProductID": p["ProductID"],
                    "QuantityOnHand": qoh,
                    "ReorderLevel": reorder_level,
                    "ReorderQuantity": reorder_qty,
                    "StockedFromDate": stocked_from,
                    "StockedUntilDate": None,
                })

    def plan_dirty_data(self):
        # Constraint-valid but semantically dirty source values for Task 2(b).
        used_customer_ids = {o["CustomerID"] for o in self.orders}
        dirty_new_customer = next(
            (c for c in self.customers if c["Batch"] == "SUBSEQUENT" and c["CustomerID"] not in used_customer_ids),
            next(c for c in self.customers if c["Batch"] == "SUBSEQUENT"),
        )
        self.dirty_cases = [
            {"Table": "CUSTOMERS", "Key": dirty_new_customer["CustomerID"], "Column": "CustomerName", "DirtyValue": "  nUr aIsYaH tan  ", "Issue": "leading/trailing spaces + inconsistent case", "Action": "TRIM + INITCAP"},
            {"Table": "CUSTOMERS", "Key": dirty_new_customer["CustomerID"], "Column": "DateOfBirth", "DirtyValue": "2035-01-01", "Issue": "future date of birth", "Action": "reject/quarantine invalid DOB"},
            {"Table": "SUPPLIERS", "Key": "SUP03", "Column": "SupplierEmail", "DirtyValue": "sales(at)easternharvest.example", "Issue": "malformed email", "Action": "validate email format; quarantine/standardize"},
            {"Table": "SUPPLIERS", "Key": "SUP03", "Column": "City", "DirtyValue": "  johor  bahru ", "Issue": "spacing/case", "Action": "TRIM + normalize spaces + INITCAP"},
            {"Table": "PRODUCTS", "Key": "P032", "Column": "ProductName", "DirtyValue": "  BODY wash 650ml  ", "Issue": "spacing/case", "Action": "TRIM + standardize case"},
            {"Table": "STAFFS", "Key": self.staff_changes[1]["StaffID"], "Column": "StaffPhoneNum", "DirtyValue": " 012  345-6789 ", "Issue": "inconsistent phone formatting", "Action": "TRIM + normalize phone"},
            {"Table": "BRANCHES", "Key": "B002", "Column": "City", "DirtyValue": "petaling  jaya", "Issue": "double spaces/case", "Action": "normalize spaces + INITCAP"},
        ]

    # ------------------------------
    # Validation
    # ------------------------------

    def validate(self):
        errors = []

        def unique(rows, key, label):
            vals = [r[key] for r in rows]
            if len(vals) != len(set(vals)):
                errors.append(f"Duplicate {label}")

        unique(self.customers, "CustomerID", "CustomerID")
        unique(self.branches, "BranchID", "BranchID")
        unique(self.staffs, "StaffID", "StaffID")
        unique(self.products, "ProductID", "ProductID")
        unique(self.price_histories, "PriceHistoryID", "PriceHistoryID")
        unique(self.orders, "OrderID", "OrderID")
        unique(self.order_items, "OrderItemID", "OrderItemID")
        unique(self.purchase_orders, "PurchaseOrderID", "PurchaseOrderID")
        unique(self.ratings, "RatingID", "RatingID")
        unique(self.return_requests, "ReturnID", "ReturnID")
        unique(self.return_items, "ReturnItemID", "ReturnItemID")
        unique(self.inventory_movements, "InventoryMovementID", "InventoryMovementID")

        order_items_by_order = defaultdict(list)
        for i in self.order_items:
            order_items_by_order[i["OrderID"]].append(i)
            if i["Quantity"] <= 0:
                errors.append(f"Non-positive ORDER_ITEMS quantity {i['OrderItemID']}")
            if i["GrossAmount"] != money(i["Quantity"] * i["UnitSellingPrice"]):
                errors.append(f"Gross mismatch {i['OrderItemID']}")
            if i["NetAmount"] != money(i["GrossAmount"] - i["DiscountAmount"]):
                errors.append(f"Net mismatch {i['OrderItemID']}")
            if i["PromotionID"] and (i["PromotionID"], i["ProductID"]) not in self.promo_product_set:
                errors.append(f"Promotion/product mismatch {i['OrderItemID']}")

        for o in self.orders:
            lines = order_items_by_order[o["OrderID"]]
            subtotal = money(sum((x["GrossAmount"] for x in lines), Decimal("0")))
            discount = money(sum((x["DiscountAmount"] for x in lines), Decimal("0")))
            grand = money(sum((x["NetAmount"] for x in lines), Decimal("0")))
            if (o["SubtotalAmount"], o["OrderDiscountAmount"], o["GrandTotal"]) != (subtotal, discount, grand):
                errors.append(f"Order header reconciliation mismatch {o['OrderID']}")

        poi_by_po = defaultdict(list)
        for i in self.purchase_order_items:
            poi_by_po[i["PurchaseOrderID"]].append(i)
            if i["QuantityReceived"] > i["QuantityOrdered"]:
                errors.append(f"PO received > ordered {i['PurchaseOrderID']}/{i['ProductID']}")
            if i["LineTotal"] != money(i["QuantityOrdered"] * i["UnitPurchaseCost"]):
                errors.append(f"PO line total mismatch {i['PurchaseOrderID']}/{i['ProductID']}")
        for po in self.purchase_orders:
            total = money(sum((x["LineTotal"] for x in poi_by_po[po["PurchaseOrderID"]]), Decimal("0")))
            if total != po["TotalAmount"]:
                errors.append(f"PO header total mismatch {po['PurchaseOrderID']}")

        oi_by_id = {x["OrderItemID"]: x for x in self.order_items}
        rr_by_id = {x["ReturnID"]: x for x in self.return_requests}
        for ri in self.return_items:
            oi = oi_by_id[ri["OrderItemID"]]
            if ri["QuantityReturned"] > oi["Quantity"]:
                errors.append(f"Return quantity exceeds sold {ri['ReturnItemID']}")
            res = rr_by_id[ri["ReturnID"]]["ResolutionType"]
            if res == "REJECTED" and ri["RefundAmount"] != money(0):
                errors.append(f"Rejected return has refund {ri['ReturnItemID']}")

        # Price version overlap check.
        for pid, versions in self.price_by_product.items():
            versions = sorted(versions, key=lambda x: x["EffectiveFrom"])
            for a, b in zip(versions, versions[1:]):
                if a["EffectiveTo"] != b["EffectiveFrom"] - timedelta(days=1):
                    errors.append(f"Price history gap/overlap {pid}")

        # Movement-derived final stock must equal BRANCH_PRODUCTS current balance.
        signed = defaultdict(int)
        for m in self.inventory_movements:
            sign = 1 if m["MovementType"] in {"RECEIPT", "RETURN_IN"} else -1
            signed[(m["BranchID"], m["ProductID"])] += sign * m["Quantity"]
        for bp in self.branch_products:
            if signed[(bp["BranchID"], bp["ProductID"])] != bp["QuantityOnHand"]:
                errors.append(f"Branch-product QOH mismatch {bp['BranchID']}/{bp['ProductID']}")
            if bp["QuantityOnHand"] < 0:
                errors.append(f"Negative QOH {bp['BranchID']}/{bp['ProductID']}")

        initial_count = sum(1 for o in self.orders if o["OrderDateTime"].date() <= INITIAL_CUTOFF)
        sub_count = len(self.orders) - initial_count
        if initial_count != self.initial_orders_target:
            errors.append(f"Initial order count {initial_count} != target {self.initial_orders_target}")
        if sub_count != self.subsequent_orders_target:
            errors.append(f"Subsequent order count {sub_count} != target {self.subsequent_orders_target}")

        # OLTP check constraints mirrored in Python for critical enums/dates.
        valid_tiers = {"NON_MEMBER", "SILVER", "GOLD", "PLATINUM"}
        for c in self.customers:
            if c["MembershipTier"] not in valid_tiers:
                errors.append(f"Bad tier {c['CustomerID']}")
            if c["MembershipTier"] == "NON_MEMBER" and c["MembershipJoinDate"] is not None:
                errors.append(f"NON_MEMBER with join date {c['CustomerID']}")
            if c["MembershipTier"] != "NON_MEMBER" and c["MembershipJoinDate"] is None:
                errors.append(f"Member missing join date {c['CustomerID']}")

        if errors:
            sample = "\n".join(errors[:30])
            raise RuntimeError(f"Synthetic data validation failed with {len(errors)} issue(s):\n{sample}")

    # ------------------------------
    # Batch/state helpers
    # ------------------------------

    def initial_stock_balance(self, branch_id: str, product_id: str) -> int:
        bal = 0
        cutoff_dt = datetime.combine(INITIAL_CUTOFF, time(23, 59, 59))
        for m in self.inventory_movements:
            if m["BranchID"] != branch_id or m["ProductID"] != product_id or m["MovementDateTime"] > cutoff_dt:
                continue
            bal += m["Quantity"] if m["MovementType"] in {"RECEIPT", "RETURN_IN"} else -m["Quantity"]
        return bal

    def rows_by_date(self, rows: Sequence[dict], field: str, initial: bool) -> list[dict]:
        out = []
        for r in rows:
            v = r[field]
            d = v.date() if isinstance(v, datetime) else v
            if (d <= INITIAL_CUTOFF) == initial:
                out.append(r)
        return out

    # ------------------------------
    # SQL output
    # ------------------------------

    def write_initial_sql(self, path: Path):
        w = SqlWriter(path, "FRESHMART OLTP INITIAL HISTORICAL SOURCE DATA (TASK 2A)")
        w.comment(f"Generated with seed {self.seed}. Expected ORDERS in this batch: {self.initial_orders_target}.")
        w.comment("Run after 01_freshmart_oltp_ddl_refined.sql and before initial OLAP ETL.")

        # Parent/master tables.
        w.insert_rows("BRANCHES", ["BranchID","BranchName","City","State","OpeningDate","ClosingDate"], [
            [b["BranchID"],b["BranchName"],b["City"],b["State"],b["OpeningDate"],None] for b in self.branches
        ])
        w.insert_rows("CUSTOMERS", ["CustomerID","CustomerName","Gender","DateOfBirth","RegisteredDate","MembershipTier","MembershipJoinDate"], [
            [c["CustomerID"],c["CustomerName"],c["Gender"],c["DateOfBirth"],c["RegisteredDate"],c["MembershipTier"],c["MembershipJoinDate"]]
            for c in self.customers if c["Batch"] == "INITIAL"
        ])
        w.insert_rows("STAFFS", ["StaffID","StaffName","StaffEmail","StaffPhoneNum","Role","HireDate","ResignedDate","BranchID"], [
            [s["StaffID"],s["StaffName"],s["StaffEmail"],s["StaffPhoneNum"],s["Role"],s["HireDate"],s["ResignedDate"],s["BranchID"]]
            for s in self.staffs if s["Batch"] == "INITIAL"
        ])
        w.insert_rows("PRODUCT_CATEGORIES", ["CategoryID","CategoryName"], [[c["CategoryID"],c["CategoryName"]] for c in self.categories])
        w.insert_rows("PRODUCTS", ["ProductID","ProductName","CategoryID","UnitMeasure","LaunchDate","DiscontinuedDate"], [
            [p["ProductID"],p["ProductName"],p["CategoryID"],p["UnitMeasure"],p["LaunchDate"],p["DiscontinuedDate"]]
            for p in self.products if p["LaunchDate"] <= INITIAL_CUTOFF
        ])

        # Price histories: hide future 2026 ending from initial snapshot by keeping last current row open.
        initial_ph = [x for x in self.price_histories if x["EffectiveFrom"] <= INITIAL_CUTOFF and self.product_by_id[x["ProductID"]]["LaunchDate"] <= INITIAL_CUTOFF]
        ph_rows = []
        for ph in initial_ph:
            eff_to = ph["EffectiveTo"]
            if eff_to and eff_to > INITIAL_CUTOFF:
                eff_to = None
            # If the next version begins in 2026, current initial row must be open-ended.
            next_versions = [x for x in self.price_by_product[ph["ProductID"]] if x["EffectiveFrom"] > ph["EffectiveFrom"]]
            if next_versions and min(x["EffectiveFrom"] for x in next_versions) > INITIAL_CUTOFF:
                eff_to = None
            ph_rows.append([ph["PriceHistoryID"],ph["ProductID"],ph["EffectiveFrom"],eff_to,ph["SellingPrice"],ph["UnitCost"]])
        w.insert_rows("PRODUCT_PRICE_HISTORY", ["PriceHistoryID","ProductID","EffectiveFrom","EffectiveTo","SellingPrice","UnitCost"], ph_rows)

        w.insert_rows("SUPPLIERS", ["SupplierID","SupplierName","SupplierEmail","SupplierPhoneNum","City","State"], [
            [s["SupplierID"],s["SupplierName"],s["SupplierEmail"],s["SupplierPhoneNum"],s["City"],s["State"]] for s in self.suppliers
        ])
        initial_promos = [p for p in self.promotions if p["StartDate"] <= INITIAL_CUTOFF]
        initial_promo_ids = {p["PromotionID"] for p in initial_promos}
        w.insert_rows("PROMOTIONS", ["PromotionID","PromotionName","PromotionType","DiscountValue","StartDate","EndDate","CampaignChannel","BudgetAmount"], [
            [p["PromotionID"],p["PromotionName"],p["PromotionType"],p["DiscountValue"],p["StartDate"],p["EndDate"],p["CampaignChannel"],p["BudgetAmount"]] for p in initial_promos
        ])
        w.insert_rows("PROMOTION_PRODUCTS", ["PromotionID","ProductID"], [
            [x["PromotionID"],x["ProductID"]] for x in self.promotion_products if x["PromotionID"] in initial_promo_ids
        ])

        # BRANCH_PRODUCTS initial state as of 2025-12-31.
        bp_initial = []
        for bp in self.branch_products:
            if bp["StockedFromDate"] <= INITIAL_CUTOFF:
                bp_initial.append([
                    bp["BranchID"],bp["ProductID"],self.initial_stock_balance(bp["BranchID"],bp["ProductID"]),
                    bp["ReorderLevel"],bp["ReorderQuantity"],bp["StockedFromDate"],bp["StockedUntilDate"]
                ])
        w.insert_rows("BRANCH_PRODUCTS", ["BranchID","ProductID","QuantityOnHand","ReorderLevel","ReorderQuantity","StockedFromDate","StockedUntilDate"], bp_initial)

        # Procurement source data.
        pos = [x for x in self.purchase_orders if x["OrderDate"] <= INITIAL_CUTOFF]
        po_ids = {x["PurchaseOrderID"] for x in pos}
        w.insert_rows("PURCHASE_ORDERS", ["PurchaseOrderID","OrderDate","ExpectedDeliveryDate","ReceivedDate","Status","SupplierID","BranchID","StaffID","TotalAmount"], [
            [x["PurchaseOrderID"],x["OrderDate"],x["ExpectedDeliveryDate"],x["ReceivedDate"],x["Status"],x["SupplierID"],x["BranchID"],x["StaffID"],x["TotalAmount"]] for x in pos
        ])
        w.insert_rows("PURCHASE_ORDER_ITEMS", ["PurchaseOrderID","ProductID","QuantityOrdered","QuantityReceived","UnitPurchaseCost","LineTotal"], [
            [x["PurchaseOrderID"],x["ProductID"],x["QuantityOrdered"],x["QuantityReceived"],x["UnitPurchaseCost"],x["LineTotal"]]
            for x in self.purchase_order_items if x["PurchaseOrderID"] in po_ids
        ])

        # Sales source data.
        orders = [x for x in self.orders if x["OrderDateTime"].date() <= INITIAL_CUTOFF]
        order_ids = {x["OrderID"] for x in orders}
        w.insert_rows("ORDERS", ["OrderID","OrderDateTime","CustomerID","BranchID","StaffID","SalesChannel","FulfillmentType","OrderStatus","SubtotalAmount","OrderDiscountAmount","GrandTotal"], [
            [x["OrderID"],x["OrderDateTime"],x["CustomerID"],x["BranchID"],x["StaffID"],x["SalesChannel"],x["FulfillmentType"],x["OrderStatus"],x["SubtotalAmount"],x["OrderDiscountAmount"],x["GrandTotal"]] for x in orders
        ])
        w.insert_rows("ORDER_ITEMS", ["OrderItemID","OrderID","ProductID","PromotionID","Quantity","UnitSellingPrice","UnitCost","DiscountAmount","GrossAmount","NetAmount"], [
            [x["OrderItemID"],x["OrderID"],x["ProductID"],x["PromotionID"],x["Quantity"],x["UnitSellingPrice"],x["UnitCost"],x["DiscountAmount"],x["GrossAmount"],x["NetAmount"]]
            for x in self.order_items if x["OrderID"] in order_ids
        ])

        # Inventory movements dated through initial cutoff.
        inv = [x for x in self.inventory_movements if x["MovementDateTime"].date() <= INITIAL_CUTOFF]
        w.insert_rows("INVENTORY_MOVEMENTS", ["InventoryMovementID","BranchID","ProductID","MovementDateTime","MovementType","Quantity"], [
            [x["InventoryMovementID"],x["BranchID"],x["ProductID"],x["MovementDateTime"],x["MovementType"],x["Quantity"]] for x in inv
        ])

        # Ratings/returns may occur after the order; only load records whose event date is within initial period.
        ratings = [x for x in self.ratings if x["RatingDateTime"].date() <= INITIAL_CUTOFF]
        w.insert_rows("ORDER_ITEM_RATINGS", ["RatingID","OrderItemID","RatingDateTime","RatingScore"], [
            [x["RatingID"],x["OrderItemID"],x["RatingDateTime"],x["RatingScore"]] for x in ratings
        ])
        rets = [x for x in self.return_requests if x["RequestDate"] <= INITIAL_CUTOFF]
        ret_ids = {x["ReturnID"] for x in rets}
        w.insert_rows("RETURN_REQUESTS", ["ReturnID","OrderID","RequestDate","ProcessedDate","StaffID","ResolutionType"], [
            [x["ReturnID"],x["OrderID"],x["RequestDate"],x["ProcessedDate"],x["StaffID"],x["ResolutionType"]] for x in rets
        ])
        w.insert_rows("RETURN_ITEMS", ["ReturnItemID","ReturnID","OrderItemID","ReturnReason","QuantityReturned","RefundAmount"], [
            [x["ReturnItemID"],x["ReturnID"],x["OrderItemID"],x["ReturnReason"],x["QuantityReturned"],x["RefundAmount"]]
            for x in self.return_items if x["ReturnID"] in ret_ids
        ])

        w.prompt("Initial source batch complete. Run Task 2(a) OLAP ETL now.")
        w.close()

    def write_subsequent_sql(self, path: Path):
        w = SqlWriter(path, "FRESHMART OLTP SUBSEQUENT / INCREMENTAL SOURCE DATA (TASK 2B)")
        w.comment(f"Generated with seed {self.seed}. Expected new ORDERS in this batch: {self.subsequent_orders_target}.")
        w.comment("Run only AFTER the initial source data and initial OLAP ETL have completed.")
        w.comment("This batch intentionally contains SCD-driving changes and dirty-but-constraint-valid data for ETL scrubbing.")

        # New master records.
        w.insert_rows("CUSTOMERS", ["CustomerID","CustomerName","Gender","DateOfBirth","RegisteredDate","MembershipTier","MembershipJoinDate"], [
            [c["CustomerID"],c["CustomerName"],c["Gender"],c["DateOfBirth"],c["RegisteredDate"],c["MembershipTier"],c["MembershipJoinDate"]]
            for c in self.customers if c["Batch"] == "SUBSEQUENT"
        ])
        w.insert_rows("STAFFS", ["StaffID","StaffName","StaffEmail","StaffPhoneNum","Role","HireDate","ResignedDate","BranchID"], [
            [s["StaffID"],s["StaffName"],s["StaffEmail"],s["StaffPhoneNum"],s["Role"],s["HireDate"],s["ResignedDate"],s["BranchID"]]
            for s in self.staffs if s["Batch"] == "SUBSEQUENT"
        ])
        w.insert_rows("PRODUCTS", ["ProductID","ProductName","CategoryID","UnitMeasure","LaunchDate","DiscontinuedDate"], [
            [p["ProductID"],p["ProductName"],p["CategoryID"],p["UnitMeasure"],p["LaunchDate"],p["DiscontinuedDate"]]
            for p in self.products if p["LaunchDate"] > INITIAL_CUTOFF
        ])

        # Apply source changes that should become SCD2 versions in OLAP.
        w.prompt("Applying CUSTOMER source changes for CUSTOMER_DIM Type 2")
        for ch in self.customer_upgrades:
            join_sql = sql_literal(ch["NewMembershipJoinDate"])
            w.statement(
                f"UPDATE CUSTOMERS SET MembershipTier = '{ch['NewTier']}', MembershipJoinDate = {join_sql} "
                f"WHERE CustomerID = '{ch['CustomerID']}';"
            )
        w.statement("COMMIT;")

        w.prompt("Applying STAFF source changes for STAFF_DIM Type 2")
        for ch in self.staff_changes:
            w.statement(
                f"UPDATE STAFFS SET Role = '{ch['NewRole']}', BranchID = '{ch['NewBranchID']}' "
                f"WHERE StaffID = '{ch['StaffID']}';"
            )
        w.statement("COMMIT;")

        w.prompt("Applying branch closure source change")
        w.statement("UPDATE BRANCHES SET ClosingDate = DATE '2026-04-30' WHERE BranchID = 'B007';")
        w.statement("COMMIT;")

        # Product 2026 price/cost changes: close prior open row, then insert new version.
        sub_ph = [x for x in self.price_histories if x["EffectiveFrom"] > INITIAL_CUTOFF]
        for ph in sub_ph:
            prev = max(
                [x for x in self.price_by_product[ph["ProductID"]] if x["EffectiveFrom"] < ph["EffectiveFrom"]],
                key=lambda x: x["EffectiveFrom"],
                default=None,
            )
            if prev:
                w.statement(
                    f"UPDATE PRODUCT_PRICE_HISTORY SET EffectiveTo = DATE '{(ph['EffectiveFrom'] - timedelta(days=1)).isoformat()}' "
                    f"WHERE PriceHistoryID = '{prev['PriceHistoryID']}';"
                )
        w.statement("COMMIT;")
        w.insert_rows("PRODUCT_PRICE_HISTORY", ["PriceHistoryID","ProductID","EffectiveFrom","EffectiveTo","SellingPrice","UnitCost"], [
            [x["PriceHistoryID"],x["ProductID"],x["EffectiveFrom"],x["EffectiveTo"],x["SellingPrice"],x["UnitCost"]] for x in sub_ph
        ])

        # New 2026 promotions and product mappings.
        sub_promos = [p for p in self.promotions if p["StartDate"] > INITIAL_CUTOFF]
        sub_promo_ids = {p["PromotionID"] for p in sub_promos}
        w.insert_rows("PROMOTIONS", ["PromotionID","PromotionName","PromotionType","DiscountValue","StartDate","EndDate","CampaignChannel","BudgetAmount"], [
            [p["PromotionID"],p["PromotionName"],p["PromotionType"],p["DiscountValue"],p["StartDate"],p["EndDate"],p["CampaignChannel"],p["BudgetAmount"]] for p in sub_promos
        ])
        w.insert_rows("PROMOTION_PRODUCTS", ["PromotionID","ProductID"], [
            [x["PromotionID"],x["ProductID"]] for x in self.promotion_products if x["PromotionID"] in sub_promo_ids
        ])

        # New branch-product rows for products introduced in 2026.
        new_bp = [bp for bp in self.branch_products if bp["StockedFromDate"] > INITIAL_CUTOFF]
        w.insert_rows("BRANCH_PRODUCTS", ["BranchID","ProductID","QuantityOnHand","ReorderLevel","ReorderQuantity","StockedFromDate","StockedUntilDate"], [
            [bp["BranchID"],bp["ProductID"],bp["QuantityOnHand"],bp["ReorderLevel"],bp["ReorderQuantity"],bp["StockedFromDate"],bp["StockedUntilDate"]] for bp in new_bp
        ])

        # New procurement rows.
        pos = [x for x in self.purchase_orders if x["OrderDate"] > INITIAL_CUTOFF]
        po_ids = {x["PurchaseOrderID"] for x in pos}
        w.insert_rows("PURCHASE_ORDERS", ["PurchaseOrderID","OrderDate","ExpectedDeliveryDate","ReceivedDate","Status","SupplierID","BranchID","StaffID","TotalAmount"], [
            [x["PurchaseOrderID"],x["OrderDate"],x["ExpectedDeliveryDate"],x["ReceivedDate"],x["Status"],x["SupplierID"],x["BranchID"],x["StaffID"],x["TotalAmount"]] for x in pos
        ])
        w.insert_rows("PURCHASE_ORDER_ITEMS", ["PurchaseOrderID","ProductID","QuantityOrdered","QuantityReceived","UnitPurchaseCost","LineTotal"], [
            [x["PurchaseOrderID"],x["ProductID"],x["QuantityOrdered"],x["QuantityReceived"],x["UnitPurchaseCost"],x["LineTotal"]]
            for x in self.purchase_order_items if x["PurchaseOrderID"] in po_ids
        ])

        # New orders/items.
        orders = [x for x in self.orders if x["OrderDateTime"].date() > INITIAL_CUTOFF]
        order_ids = {x["OrderID"] for x in orders}
        w.insert_rows("ORDERS", ["OrderID","OrderDateTime","CustomerID","BranchID","StaffID","SalesChannel","FulfillmentType","OrderStatus","SubtotalAmount","OrderDiscountAmount","GrandTotal"], [
            [x["OrderID"],x["OrderDateTime"],x["CustomerID"],x["BranchID"],x["StaffID"],x["SalesChannel"],x["FulfillmentType"],x["OrderStatus"],x["SubtotalAmount"],x["OrderDiscountAmount"],x["GrandTotal"]] for x in orders
        ])
        w.insert_rows("ORDER_ITEMS", ["OrderItemID","OrderID","ProductID","PromotionID","Quantity","UnitSellingPrice","UnitCost","DiscountAmount","GrossAmount","NetAmount"], [
            [x["OrderItemID"],x["OrderID"],x["ProductID"],x["PromotionID"],x["Quantity"],x["UnitSellingPrice"],x["UnitCost"],x["DiscountAmount"],x["GrossAmount"],x["NetAmount"]]
            for x in self.order_items if x["OrderID"] in order_ids
        ])

        # Inventory movements that occurred after initial cutoff. Includes late ratings/returns side-effects.
        inv = [x for x in self.inventory_movements if x["MovementDateTime"].date() > INITIAL_CUTOFF]
        w.insert_rows("INVENTORY_MOVEMENTS", ["InventoryMovementID","BranchID","ProductID","MovementDateTime","MovementType","Quantity"], [
            [x["InventoryMovementID"],x["BranchID"],x["ProductID"],x["MovementDateTime"],x["MovementType"],x["Quantity"]] for x in inv
        ])

        # Ratings and returns after initial cutoff, including those tied to late-December 2025 sales.
        ratings = [x for x in self.ratings if x["RatingDateTime"].date() > INITIAL_CUTOFF]
        w.insert_rows("ORDER_ITEM_RATINGS", ["RatingID","OrderItemID","RatingDateTime","RatingScore"], [
            [x["RatingID"],x["OrderItemID"],x["RatingDateTime"],x["RatingScore"]] for x in ratings
        ])
        rets = [x for x in self.return_requests if x["RequestDate"] > INITIAL_CUTOFF]
        ret_ids = {x["ReturnID"] for x in rets}
        w.insert_rows("RETURN_REQUESTS", ["ReturnID","OrderID","RequestDate","ProcessedDate","StaffID","ResolutionType"], [
            [x["ReturnID"],x["OrderID"],x["RequestDate"],x["ProcessedDate"],x["StaffID"],x["ResolutionType"]] for x in rets
        ])
        w.insert_rows("RETURN_ITEMS", ["ReturnItemID","ReturnID","OrderItemID","ReturnReason","QuantityReturned","RefundAmount"], [
            [x["ReturnItemID"],x["ReturnID"],x["OrderItemID"],x["ReturnReason"],x["QuantityReturned"],x["RefundAmount"]]
            for x in self.return_items if x["ReturnID"] in ret_ids
        ])

        # Update pre-existing BRANCH_PRODUCTS current balances after 2026 activity.
        w.prompt("Refreshing BRANCH_PRODUCTS current QuantityOnHand after incremental movements")
        for bp in self.branch_products:
            if bp["StockedFromDate"] <= INITIAL_CUTOFF:
                w.statement(
                    f"UPDATE BRANCH_PRODUCTS SET QuantityOnHand = {bp['QuantityOnHand']}, "
                    f"ReorderLevel = {bp['ReorderLevel']}, ReorderQuantity = {bp['ReorderQuantity']} "
                    f"WHERE BranchID = '{bp['BranchID']}' AND ProductID = '{bp['ProductID']}';"
                )
        w.statement("COMMIT;")

        # Intentionally dirty source values for scrubbing demonstration.
        w.prompt("Injecting deliberate dirty-but-constraint-valid source values for Task 2(b) scrubbing")
        dirty_customer_id = self.dirty_cases[0]["Key"]
        w.statement(f"UPDATE CUSTOMERS SET CustomerName = '  nUr aIsYaH tan  ', DateOfBirth = DATE '2035-01-01' WHERE CustomerID = '{dirty_customer_id}';")
        w.statement("UPDATE SUPPLIERS SET SupplierEmail = 'sales(at)easternharvest.example', City = '  johor  bahru ' WHERE SupplierID = 'SUP03';")
        w.statement("UPDATE PRODUCTS SET ProductName = '  BODY wash 650ml  ' WHERE ProductID = 'P032';")
        w.statement(f"UPDATE STAFFS SET StaffPhoneNum = ' 012  345-6789 ' WHERE StaffID = '{self.staff_changes[1]['StaffID']}';")
        w.statement("UPDATE BRANCHES SET City = 'petaling  jaya' WHERE BranchID = 'B002';")
        w.statement("COMMIT;")

        w.prompt("Subsequent source batch complete. Run Task 2(b) incremental/scrubbing OLAP ETL now.")
        w.close()

    def write_validation_sql(self, path: Path):
        text = r"""SET DEFINE OFF
SET PAGESIZE 100
SET LINESIZE 220
SET FEEDBACK ON

PROMPT ============================================================
PROMPT FRESHMART OLTP SYNTHETIC SOURCE VALIDATION
PROMPT ============================================================

PROMPT --- TABLE COUNTS ---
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

PROMPT --- EXPECT APPROXIMATELY 50,000 ORDERS TOTAL ---
SELECT COUNT(*) total_orders,
       SUM(CASE WHEN OrderDateTime < TIMESTAMP '2026-01-01 00:00:00' THEN 1 ELSE 0 END) initial_orders,
       SUM(CASE WHEN OrderDateTime >= TIMESTAMP '2026-01-01 00:00:00' THEN 1 ELSE 0 END) subsequent_orders
FROM ORDERS;

PROMPT --- ORDER HEADER RECONCILIATION: EXPECT 0 MISMATCHES ---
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

PROMPT --- PURCHASE HEADER RECONCILIATION: EXPECT 0 MISMATCHES ---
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

PROMPT --- PROMOTION PRODUCT VALIDATION: EXPECT 0 INVALID LINKS ---
SELECT COUNT(*) invalid_promotion_item_links
FROM ORDER_ITEMS oi
WHERE oi.PromotionID IS NOT NULL
  AND NOT EXISTS (
      SELECT 1 FROM PROMOTION_PRODUCTS pp
      WHERE pp.PromotionID = oi.PromotionID
        AND pp.ProductID = oi.ProductID
  );

PROMPT --- RETURN QUANTITY VALIDATION: EXPECT 0 INVALID ROWS ---
SELECT COUNT(*) invalid_return_quantities
FROM RETURN_ITEMS ri
JOIN ORDER_ITEMS oi ON oi.OrderItemID = ri.OrderItemID
WHERE ri.QuantityReturned > oi.Quantity;

PROMPT --- REJECTED RETURN REFUND RULE: EXPECT 0 INVALID ROWS ---
SELECT COUNT(*) rejected_with_refund
FROM RETURN_ITEMS ri
JOIN RETURN_REQUESTS rr ON rr.ReturnID = ri.ReturnID
WHERE rr.ResolutionType = 'REJECTED'
  AND ri.RefundAmount <> 0;

PROMPT --- MOVEMENT-DERIVED STOCK VS BRANCH_PRODUCTS: EXPECT 0 MISMATCHES ---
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

PROMPT --- COMPLETED SALES ONLY ARE EXPECTED TO CREATE SALE MOVEMENTS ---
SELECT o.OrderStatus, COUNT(*) order_item_count
FROM ORDERS o
JOIN ORDER_ITEMS oi ON oi.OrderID = o.OrderID
GROUP BY o.OrderStatus
ORDER BY o.OrderStatus;

PROMPT --- YEARLY COMPLETED SALES TREND SOURCE CHECK ---
SELECT EXTRACT(YEAR FROM OrderDateTime) sales_year,
       COUNT(DISTINCT OrderID) orders,
       ROUND(SUM(GrandTotal),2) header_net_sales
FROM ORDERS
WHERE OrderStatus = 'COMPLETED'
GROUP BY EXTRACT(YEAR FROM OrderDateTime)
ORDER BY sales_year;

PROMPT --- CHANNEL ADOPTION CHECK ---
SELECT EXTRACT(YEAR FROM OrderDateTime) sales_year,
       SalesChannel,
       COUNT(*) orders
FROM ORDERS
GROUP BY EXTRACT(YEAR FROM OrderDateTime), SalesChannel
ORDER BY sales_year, SalesChannel;

PROMPT --- DELIBERATE DIRTY SOURCE CASES (EXPECTED AFTER SUBSEQUENT SCRIPT) ---
SELECT CustomerID, CustomerName, DateOfBirth FROM CUSTOMERS WHERE DateOfBirth > SYSDATE;
SELECT SupplierID, SupplierEmail, City FROM SUPPLIERS WHERE SupplierID = 'SUP03';
SELECT ProductID, ProductName FROM PRODUCTS WHERE ProductID = 'P032';
SELECT BranchID, City FROM BRANCHES WHERE BranchID = 'B002';

PROMPT ============================================================
PROMPT END SOURCE VALIDATION
PROMPT ============================================================
"""
        path.write_text(text, encoding="utf-8")

    def write_manifest(self, path: Path):
        order_by_id = {o["OrderID"]: o for o in self.orders}
        completed_orders = sum(1 for o in self.orders if o["OrderStatus"] == "COMPLETED")
        initial_orders = sum(1 for o in self.orders if o["OrderDateTime"].date() <= INITIAL_CUTOFF)
        sub_orders = len(self.orders) - initial_orders
        manifest = {
            "generator_seed": self.seed,
            "period": {"start": DATA_START.isoformat(), "initial_cutoff": INITIAL_CUTOFF.isoformat(), "subsequent_end": DATA_END.isoformat()},
            "order_targets": {"initial": self.initial_orders_target, "subsequent": self.subsequent_orders_target, "total": self.initial_orders_target + self.subsequent_orders_target},
            "generated_counts": {
                "CUSTOMERS": len(self.customers),
                "BRANCHES": len(self.branches),
                "STAFFS": len(self.staffs),
                "PRODUCT_CATEGORIES": len(self.categories),
                "PRODUCTS": len(self.products),
                "PRODUCT_PRICE_HISTORY": len(self.price_histories),
                "BRANCH_PRODUCTS": len(self.branch_products),
                "INVENTORY_MOVEMENTS": len(self.inventory_movements),
                "PROMOTIONS": len(self.promotions),
                "PROMOTION_PRODUCTS": len(self.promotion_products),
                "ORDERS": len(self.orders),
                "ORDER_ITEMS": len(self.order_items),
                "SUPPLIERS": len(self.suppliers),
                "PURCHASE_ORDERS": len(self.purchase_orders),
                "PURCHASE_ORDER_ITEMS": len(self.purchase_order_items),
                "ORDER_ITEM_RATINGS": len(self.ratings),
                "RETURN_REQUESTS": len(self.return_requests),
                "RETURN_ITEMS": len(self.return_items),
            },
            "order_split": {"initial": initial_orders, "subsequent": sub_orders, "completed_total": completed_orders},
            "scd2_source_changes": {
                "CUSTOMER_DIM_membership_tier": [
                    {**x, "ChangeDate": x["ChangeDate"].isoformat(), "NewMembershipJoinDate": x["NewMembershipJoinDate"].isoformat() if x["NewMembershipJoinDate"] else None}
                    for x in self.customer_upgrades
                ],
                "STAFF_DIM_role_branch": [
                    {**x, "ChangeDate": x["ChangeDate"].isoformat()} for x in self.staff_changes
                ],
                "PRODUCT_DIM_price_cost": [
                    {
                        "ProductID": x["ProductID"],
                        "EffectiveFrom": x["EffectiveFrom"].isoformat(),
                        "SellingPrice": str(x["SellingPrice"]),
                        "UnitCost": str(x["UnitCost"]),
                    }
                    for x in self.price_histories if x["EffectiveFrom"] > INITIAL_CUTOFF
                ],
            },
            "synthetic_scenarios": {
                "annual_order_growth": "Normalized 7% annual weighting for 2020-2025",
                "weekend_lift": "+20% date-selection weight",
                "nov_dec_lift": "+27% date-selection weight",
                "jun_jul_lift": "+15% date-selection weight",
                "weak_periods": ["2023-09", "2024-02-15..2024-03-10"],
                "fast_growth_branch": "B006 (Kota Kinabalu), opened 2024, ~22% annual growth weighting",
                "plateau_branch": "B003 (Shah Alam)",
                "branch_closure": "B007 closes 2026-04-30",
                "elastic_price_product": "P014",
                "necessity_price_product": "P001",
                "cost_squeeze_product": "P020",
                "promotion_A": "PR001",
                "promotion_B": "PR002",
                "promotion_C": "PR003",
                "digital_promotion": "PR005",
                "supplier_low_cost_stable": "SUP01",
                "supplier_high_fill": "SUP02",
                "supplier_deterioration": "SUP03 during 2024-Q4/2025-Jan",
                "supplier_recovery": "SUP04 improves after 2024-07",
                "stock_shortage_targets": ["B006/P001 late-2024 delayed SUP03 replenishment"],
                "quality_incidents": ["P019 during 2024-09", "P040 during 2025-02..2025-03"],
            },
            "dirty_data_cases": self.dirty_cases,
            "notes": [
                "Task 3 should query OLAP only; these rows are OLTP source data.",
                "SALES_FACT ETL should load only COMPLETED orders.",
                "Promotion budgets are non-additive in OLAP.",
                "Subsequent batch dirtiness is deliberate and remains accepted by OLTP constraints.",
            ],
        }
        path.write_text(json.dumps(manifest, indent=2, default=str), encoding="utf-8")

    def run(self, out_dir: Path):
        self.generate_master_data()
        self.generate_procurement_and_opening_stock()
        self.generate_orders()
        self.generate_ratings_and_returns()
        self.finalize_branch_products()
        self.plan_dirty_data()
        self.validate()
        out_dir.mkdir(parents=True, exist_ok=True)
        self.write_initial_sql(out_dir / "03_freshmart_oltp_initial_data.sql")
        self.write_subsequent_sql(out_dir / "04_freshmart_oltp_subsequent_data.sql")
        self.write_validation_sql(out_dir / "05_freshmart_oltp_source_validation.sql")
        self.write_manifest(out_dir / "freshmart_synthetic_manifest.json")


def parse_args():
    p = argparse.ArgumentParser(description="Generate FreshMart synthetic OLTP SQL*Plus seed scripts")
    p.add_argument("--out-dir", default="generated_freshmart_data", help="Output directory")
    p.add_argument("--seed", type=int, default=3003, help="Deterministic random seed")
    p.add_argument("--initial-orders", type=int, default=45000, help="Historical orders through 2025-12-31")
    p.add_argument("--subsequent-orders", type=int, default=5000, help="Incremental 2026 orders")
    return p.parse_args()


def main():
    args = parse_args()
    out_dir = Path(args.out_dir)
    gen = FreshMartGenerator(args.seed, args.initial_orders, args.subsequent_orders)
    gen.run(out_dir)
    print("FreshMart synthetic OLTP generation completed.")
    print(f"Output directory: {out_dir.resolve()}")
    print(f"Orders: {len(gen.orders):,} ({args.initial_orders:,} initial + {args.subsequent_orders:,} subsequent)")
    print(f"Order items: {len(gen.order_items):,}")
    print(f"Inventory movements: {len(gen.inventory_movements):,}")
    print(f"Purchase orders: {len(gen.purchase_orders):,}")
    print(f"Ratings: {len(gen.ratings):,}; returns: {len(gen.return_requests):,} requests / {len(gen.return_items):,} items")
    print("Python validation: PASSED")


if __name__ == "__main__":
    main()
