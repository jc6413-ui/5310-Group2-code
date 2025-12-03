-- ============================================
-- Project Checkpoint 3 — Database Schema (PostgreSQL)
-- ============================================

-- Idempotent cleanup: drop tables in dependency order
DROP TABLE IF EXISTS sales CASCADE;
DROP TABLE IF EXISTS products CASCADE;
DROP TABLE IF EXISTS categories CASCADE;
DROP TABLE IF EXISTS customers CASCADE;
DROP TABLE IF EXISTS employees CASCADE;
DROP TABLE IF EXISTS cities CASCADE;
DROP TABLE IF EXISTS countries CASCADE;

-- =====================
-- Reference Dimensions
-- =====================
CREATE TABLE countries (
    country_id     INTEGER PRIMARY KEY,
    country_name   VARCHAR(100) NOT NULL,
    country_code   VARCHAR(3),
    CONSTRAINT uq_country_name UNIQUE (country_name),
    -- Allows uniqueness while permitting NULL values (Postgres treats NULLs as distinct by default)
    CONSTRAINT uq_country_code UNIQUE NULLS NOT DISTINCT (country_code)
);

CREATE TABLE cities (
    city_id     INTEGER PRIMARY KEY,
    city_name   VARCHAR(120) NOT NULL,
    zipcode     VARCHAR(20)  NOT NULL,
    country_id  INTEGER      NOT NULL,
    CONSTRAINT fk_cities_country
        FOREIGN KEY (country_id) REFERENCES countries(country_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
);
CREATE INDEX idx_cities_country ON cities(country_id);
CREATE INDEX idx_cities_zip ON cities(zipcode);

-- =====================
-- Entities (Customers & Employees)
-- =====================
CREATE TABLE customers (
    customer_id     INTEGER PRIMARY KEY,
    first_name      VARCHAR(60)  NOT NULL,
    middle_initial  CHAR(1),
    last_name       VARCHAR(60)  NOT NULL,
    city_id         INTEGER      NOT NULL,
    address         VARCHAR(200) NOT NULL,
    CONSTRAINT fk_customers_city
        FOREIGN KEY (city_id) REFERENCES cities(city_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
);
CREATE INDEX idx_customers_city ON customers(city_id);

CREATE TABLE employees (
    employee_id     INTEGER PRIMARY KEY,
    first_name      VARCHAR(60) NOT NULL,
    middle_initial  CHAR(1),
    last_name       VARCHAR(60) NOT NULL,
    birth_date      DATE        NOT NULL,
    gender          VARCHAR(10) NOT NULL,
    city_id         INTEGER     NOT NULL,
    hire_date       DATE        NOT NULL,
    CONSTRAINT fk_employees_city
        FOREIGN KEY (city_id) REFERENCES cities(city_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_employees_gender
        CHECK (gender IN ('Male','Female','Other','Unspecified'))
);
CREATE INDEX idx_employees_city ON employees(city_id);

-- =====================
-- Product Dimension
-- =====================
CREATE TABLE categories (
    category_id    INTEGER PRIMARY KEY,
    category_name  VARCHAR(100) NOT NULL,
    CONSTRAINT uq_category_name UNIQUE (category_name)
);

CREATE TABLE products (
    product_id     INTEGER PRIMARY KEY,
    product_name   VARCHAR(200) NOT NULL,
    price          NUMERIC(12,2) NOT NULL CHECK (price >= 0),
    category_id    INTEGER NOT NULL,
    class          VARCHAR(50),
    modify_date    DATE,
    resistant      BOOLEAN,
    is_allergic    BOOLEAN,
    vitality_days  INTEGER CHECK (vitality_days IS NULL OR vitality_days >= 0),
    CONSTRAINT fk_products_category
        FOREIGN KEY (category_id) REFERENCES categories(category_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
);
CREATE INDEX idx_products_category ON products(category_id);
CREATE INDEX idx_products_price ON products(price);

-- =====================
-- Fact Table (Sales Transactions)
-- =====================
CREATE TABLE sales (
    sales_id           BIGINT PRIMARY KEY,
    sales_person_id    INTEGER NOT NULL,
    customer_id        INTEGER NOT NULL,
    product_id         INTEGER NOT NULL,
    quantity           INTEGER NOT NULL CHECK (quantity > 0),
    discount           NUMERIC(5,4) NOT NULL DEFAULT 0 CHECK (discount >= 0 AND discount <= 1),
    total_price        NUMERIC(14,2) NOT NULL,
    sales_date         DATE,
    transaction_number VARCHAR(40) NOT NULL,
    CONSTRAINT uq_sales_txn UNIQUE (transaction_number),
    CONSTRAINT fk_sales_employee
        FOREIGN KEY (sales_person_id) REFERENCES employees(employee_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_sales_customer
        FOREIGN KEY (customer_id) REFERENCES customers(customer_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_sales_product
        FOREIGN KEY (product_id) REFERENCES products(product_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
);
CREATE INDEX idx_sales_employee ON sales(sales_person_id);
CREATE INDEX idx_sales_customer ON sales(customer_id);
CREATE INDEX idx_sales_product  ON sales(product_id);
CREATE INDEX idx_sales_date     ON sales(sales_date);

-- =====================
-- Trigger: Automatically calculate total_price and set default sales_date
-- =====================
CREATE OR REPLACE FUNCTION trg_sales_set_total_price()
RETURNS TRIGGER AS $$
DECLARE
    unit_price NUMERIC(12,2);
BEGIN
    -- If sales_date is NULL, default to the current date
    IF NEW.sales_date IS NULL THEN
        NEW.sales_date := CURRENT_DATE;
    END IF;

    -- Validate discount range
    IF NEW.discount < 0 OR NEW.discount > 1 THEN
        RAISE EXCEPTION 'Discount must be between 0 and 1. Received %', NEW.discount;
    END IF;

    -- Retrieve unit price from the products table
    SELECT price INTO unit_price FROM products WHERE product_id = NEW.product_id;
    IF unit_price IS NULL THEN
        RAISE EXCEPTION 'Product % not found when computing total_price', NEW.product_id;
    END IF;

    -- Calculate total_price (rounded to 2 decimal places)
    NEW.total_price := ROUND( (unit_price * NEW.quantity) * (1 - COALESCE(NEW.discount,0)) , 2);

    RETURN NEW;
END; $$ LANGUAGE plpgsql;

-- Recreate trigger to ensure correct binding
DROP TRIGGER IF EXISTS before_sales_set_total_price ON sales;
CREATE TRIGGER before_sales_set_total_price
BEFORE INSERT OR UPDATE OF product_id, quantity, discount, sales_date
ON sales
FOR EACH ROW
EXECUTE FUNCTION trg_sales_set_total_price();

-- =====================
-- QA View: Enriched Sales Report
-- =====================
CREATE OR REPLACE VIEW v_sales_enriched AS
SELECT s.sales_id, s.transaction_number, s.sales_date,
       c.first_name || ' ' || c.last_name AS customer_name,
       e.first_name || ' ' || e.last_name AS employee_name,
       p.product_name, p.price, s.quantity, s.discount, s.total_price
FROM sales s
JOIN customers c ON c.customer_id = s.customer_id
JOIN employees e ON e.employee_id = s.sales_person_id
JOIN products  p ON p.product_id  = s.product_id;
