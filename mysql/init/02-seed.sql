INSERT INTO customers (name, email) VALUES
  ('Dana Levi',   'dana@example.com'),
  ('Yossi Cohen', 'yossi@example.com'),
  ('Noa Mizrahi', 'noa@example.com');

INSERT INTO products (name, price, stock) VALUES
  ('Keyboard', 249.90, 40),
  ('Mouse',     89.90, 120),
  ('Monitor',  899.00, 15);

INSERT INTO orders (customer_id, product_id, quantity, status) VALUES
  (1, 3, 1, 'paid'),
  (2, 1, 2, 'pending'),
  (3, 2, 1, 'shipped');
