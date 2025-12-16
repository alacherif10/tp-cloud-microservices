-- ============================================
-- MODULE 8 : OPTIMISATION SQL
-- ============================================

\c usersdb

-- ============================================
-- PARTIE 1 : AJOUT D'INDEX
-- ============================================

-- Index sur email (déjà existant mais on le vérifie)
CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);

-- Index sur role_id pour optimiser les jointures
CREATE INDEX IF NOT EXISTS idx_users_role_id ON users(role_id);

-- Index sur category_id pour optimiser les jointures
CREATE INDEX IF NOT EXISTS idx_products_category_id ON products(category_id);

-- Index sur price pour les recherches par fourchette de prix
CREATE INDEX IF NOT EXISTS idx_products_price ON products(price);

-- Index sur stock pour trouver les produits en rupture
CREATE INDEX IF NOT EXISTS idx_products_stock ON products(stock);

-- Index sur user_id dans orders
CREATE INDEX IF NOT EXISTS idx_orders_user_id ON orders(user_id);

-- Index sur status dans orders (pour filtrer par statut)
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);

-- Index sur created_at dans orders (pour trier par date)
CREATE INDEX IF NOT EXISTS idx_orders_created_at ON orders(created_at DESC);

-- Index composé sur order_items (order_id + product_id)
CREATE INDEX IF NOT EXISTS idx_order_items_order_product ON order_items(order_id, product_id);

-- Index sur product_id dans order_items
CREATE INDEX IF NOT EXISTS idx_order_items_product_id ON order_items(product_id);

-- Index pour recherche textuelle sur nom de produit
CREATE INDEX IF NOT EXISTS idx_products_name_trgm ON products USING gin(name gin_trgm_ops);

-- Afficher les index créés
\di

-- ============================================
-- PARTIE 2 : STATISTIQUES AVANT OPTIMISATION
-- ============================================

-- Taille des tables
SELECT 
    schemaname,
    tablename,
    pg_size_pretty(pg_total_relation_size(schemaname||'.'||tablename)) AS size
FROM pg_tables
WHERE schemaname = 'public'
ORDER BY pg_total_relation_size(schemaname||'.'||tablename) DESC;

-- Statistiques sur les index
SELECT
    schemaname,
    tablename,
    indexname,
    pg_size_pretty(pg_relation_size(indexrelid)) AS index_size
FROM pg_stat_user_indexes
WHERE schemaname = 'public'
ORDER BY pg_relation_size(indexrelid) DESC;

-- ============================================
-- PARTIE 3 : REQUÊTES OPTIMISÉES
-- ============================================

-- REQUÊTE 1 (AVANT) : Récupérer les utilisateurs avec leur rôle (scan complet)
-- Version lente
EXPLAIN ANALYZE
SELECT u.id, u.name, u.email, r.name as role_name
FROM users u
LEFT JOIN roles r ON u.role_id = r.id
WHERE u.email LIKE '%example%';

-- REQUÊTE 1 (APRÈS) : Utiliser l'index sur email
-- Version optimisée
EXPLAIN ANALYZE
SELECT u.id, u.name, u.email, r.name as role_name
FROM users u
LEFT JOIN roles r ON u.role_id = r.id
WHERE u.email = 'alice@example.com';

-- ============================================

-- REQUÊTE 2 (AVANT) : Produits d'une catégorie sans limite
-- Version lente
EXPLAIN ANALYZE
SELECT p.id, p.name, p.price, p.stock, c.name as category
FROM products p
JOIN categories c ON p.category_id = c.id
ORDER BY p.created_at DESC;

-- REQUÊTE 2 (APRÈS) : Avec LIMIT et projections ciblées
-- Version optimisée
EXPLAIN ANALYZE
SELECT p.id, p.name, p.price, c.name as category
FROM products p
JOIN categories c ON p.category_id = c.id
WHERE p.stock > 0
ORDER BY p.price DESC
LIMIT 10;

-- ============================================

-- REQUÊTE 3 (AVANT) : Commandes avec tous les détails
-- Version lente
EXPLAIN ANALYZE
SELECT o.*, u.name, u.email, oi.*, p.name
FROM orders o
JOIN users u ON o.user_id = u.id
JOIN order_items oi ON o.id = oi.order_id
JOIN products p ON oi.product_id = p.id;

-- REQUÊTE 3 (APRÈS) : Projection ciblée et condition
-- Version optimisée
EXPLAIN ANALYZE
SELECT 
    o.id,
    o.total,
    o.status,
    u.name as user_name,
    COUNT(oi.id) as items_count
FROM orders o
JOIN users u ON o.user_id = u.id
JOIN order_items oi ON o.id = oi.order_id
WHERE o.status = 'pending'
GROUP BY o.id, o.total, o.status, u.name
ORDER BY o.created_at DESC
LIMIT 20;

-- ============================================
-- PARTIE 4 : REQUÊTES COMPLEXES OPTIMISÉES
-- ============================================

-- Meilleurs clients (avec agrégation optimisée)
EXPLAIN ANALYZE
SELECT 
    u.id,
    u.name,
    u.email,
    COUNT(o.id) as order_count,
    SUM(o.total) as total_spent
FROM users u
JOIN orders o ON u.id = o.user_id
WHERE o.status IN ('delivered', 'shipped')
GROUP BY u.id, u.name, u.email
HAVING SUM(o.total) > 100
ORDER BY total_spent DESC
LIMIT 10;

-- Produits les plus vendus
EXPLAIN ANALYZE
SELECT 
    p.id,
    p.name,
    p.price,
    SUM(oi.quantity) as total_sold,
    SUM(oi.subtotal) as revenue
FROM products p
JOIN order_items oi ON p.id = oi.product_id
JOIN orders o ON oi.order_id = o.id
WHERE o.status = 'delivered'
GROUP BY p.id, p.name, p.price
ORDER BY total_sold DESC
LIMIT 10;

-- ============================================
-- PARTIE 5 : ANALYSE DE PERFORMANCE
-- ============================================

-- Cache hit ratio (devrait être > 90%)
SELECT 
    sum(heap_blks_read) as heap_read,
    sum(heap_blks_hit)  as heap_hit,
    round(sum(heap_blks_hit) / (sum(heap_blks_hit) + sum(heap_blks_read)) * 100, 2) as cache_hit_ratio
FROM pg_statio_user_tables;

-- Index non utilisés
SELECT 
    schemaname,
    tablename,
    indexname,
    idx_scan,
    idx_tup_read,
    idx_tup_fetch
FROM pg_stat_user_indexes
WHERE idx_scan = 0
AND indexname NOT LIKE 'pg_toast%'
ORDER BY schemaname, tablename;

-- Tables les plus consultées
SELECT 
    schemaname,
    tablename,
    seq_scan,
    seq_tup_read,
    idx_scan,
    idx_tup_fetch,
    n_tup_ins as inserts,
    n_tup_upd as updates,
    n_tup_del as deletes
FROM pg_stat_user_tables
WHERE schemaname = 'public'
ORDER BY seq_scan + idx_scan DESC;

-- ============================================
-- PARTIE 6 : VACUUM ET MAINTENANCE
-- ============================================

-- Analyser les statistiques des tables
ANALYZE users;
ANALYZE products;
ANALYZE orders;
ANALYZE order_items;

-- Nettoyer les tables (libérer l'espace)
VACUUM ANALYZE users;
VACUUM ANALYZE products;

-- ============================================
-- PARTIE 7 : PROPOSITIONS D'AMÉLIORATION
-- ============================================

-- Afficher un résumé
DO $$
BEGIN
    RAISE NOTICE '========================================';
    RAISE NOTICE 'RÉSUMÉ DES OPTIMISATIONS';
    RAISE NOTICE '========================================';
    RAISE NOTICE '1. Index créés sur : email, role_id, category_id, price, stock';
    RAISE NOTICE '2. Requêtes optimisées avec : LIMIT, WHERE, projections ciblées';
    RAISE NOTICE '3. Analyse EXPLAIN ANALYZE effectuée';
    RAISE NOTICE '4. VACUUM ANALYZE exécuté pour mettre à jour les stats';
    RAISE NOTICE '';
    RAISE NOTICE 'AMÉLIORATIONS PROPOSÉES :';
    RAISE NOTICE '- Partitionnement des tables orders par date';
    RAISE NOTICE '- Mise en cache Redis des produits populaires';
    RAISE NOTICE '- Index BRIN pour les très grandes tables';
    RAISE NOTICE '- Réplication en lecture seule pour les rapports';
    RAISE NOTICE '========================================';
END $$;