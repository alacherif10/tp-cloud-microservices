-- Supprimer l'ancienne table
DROP TABLE IF EXISTS users CASCADE;

-- Créer la table roles
CREATE TABLE roles (
    id SERIAL PRIMARY KEY,
    name VARCHAR(50) UNIQUE NOT NULL,
    description TEXT
);

-- Insérer les rôles
INSERT INTO roles (name, description) VALUES
    ('admin', 'Administrateur'),
    ('user', 'Utilisateur normal'),
    ('manager', 'Gestionnaire');

-- Créer la nouvelle table users avec role_id
CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    email VARCHAR(100) UNIQUE NOT NULL,
    password VARCHAR(255) NOT NULL DEFAULT 'password123',
    role_id INTEGER DEFAULT 2,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (role_id) REFERENCES roles(id)
);

-- Ajouter des index
CREATE INDEX idx_users_email ON users(email);

-- Insérer des utilisateurs de test
INSERT INTO users (name, email, password, role_id) VALUES
    ('Admin User', 'admin@example.com', 'admin123', 1),
    ('Alice Dupont', 'alice@example.com', 'alice123', 2),
    ('Bob Martin', 'bob@example.com', 'bob123', 2);

-- Créer la table categories
CREATE TABLE categories (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) UNIQUE NOT NULL,
    description TEXT
);

-- Insérer des catégories
INSERT INTO categories (name, description) VALUES
    ('Électronique', 'Produits high-tech'),
    ('Vêtements', 'Habits et accessoires'),
    ('Alimentation', 'Produits alimentaires');

-- Créer la table products
CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL,
    description TEXT,
    price DECIMAL(10, 2) NOT NULL CHECK (price >= 0),
    stock INTEGER DEFAULT 0 CHECK (stock >= 0),
    category_id INTEGER NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (category_id) REFERENCES categories(id)
);

-- Ajouter des index
CREATE INDEX idx_products_category ON products(category_id);

-- Insérer des produits de test
INSERT INTO products (name, description, price, stock, category_id) VALUES
    ('Laptop Dell', 'Ordinateur portable', 1299.99, 15, 1),
    ('iPhone 15', 'Smartphone Apple', 1199.99, 30, 1),
    ('T-shirt Nike', 'T-shirt sport', 29.99, 100, 2),
    ('Pain Bio', 'Pain complet', 3.50, 200, 3);