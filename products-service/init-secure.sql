-- ============================================
-- CRÉATION D'UN UTILISATEUR AVEC DROITS LIMITÉS
-- ============================================

-- Supprimer l'utilisateur s'il existe déjà
DROP USER IF EXISTS app_user;

-- Créer l'utilisateur applicatif
CREATE USER app_user WITH PASSWORD 'AppUs3r@2024!';

-- Donner les droits CONNECT sur la base
GRANT CONNECT ON DATABASE usersdb TO app_user;

-- Se connecter à la base usersdb
\c usersdb

-- Donner les droits USAGE sur le schéma public
GRANT USAGE ON SCHEMA public TO app_user;

-- Donner les droits SELECT, INSERT, UPDATE, DELETE sur les tables
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_user;

-- Donner les droits sur les séquences (pour les SERIAL)
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO app_user;

-- Configurer les droits par défaut pour les futures tables
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_user;

ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO app_user;

-- Empêcher app_user de créer/supprimer des tables
REVOKE CREATE ON SCHEMA public FROM app_user;

-- Log de confirmation
DO $$
BEGIN
    RAISE NOTICE 'Utilisateur app_user créé avec droits limités';
END $$;