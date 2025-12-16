const express = require('express');
const { Pool } = require('pg');
const bodyParser = require('body-parser');
const redis = require('redis');  // ← CETTE LIGNE DOIT ÊTRE LÀ !
const promClient = require('prom-client');
const app = express();
app.use(bodyParser.json());
// ============================================
// CONFIGURATION REDIS
// ============================================
const redisClient = redis.createClient({
  socket: {
    host: process.env.REDIS_HOST || 'localhost',
    port: process.env.REDIS_PORT || 6379
  }
});

redisClient.on('error', (err) => {
  console.error('❌ Erreur Redis:', err);
});

redisClient.on('connect', () => {
  console.log('✅ Connecté à Redis');
});

(async () => {
  await redisClient.connect();
})();

// ============================================
// CONFIGURATION POSTGRESQL
// ============================================
const pool = new Pool({
  host: process.env.DB_HOST || 'localhost',
  port: process.env.DB_PORT || 5432,
  user: process.env.DB_USER || 'admin',
  password: process.env.DB_PASSWORD || 'password123',
  database: process.env.DB_NAME || 'usersdb'
});

pool.connect((err, client, release) => {
  if (err) {
    console.error('❌ Erreur connexion PostgreSQL:', err.stack);
  } else {
    console.log('✅ Connecté à PostgreSQL');
    release();
  }
});

// ============================================
// ROUTES API AVEC CACHE
// ============================================

// GET /products - Lister tous les produits (AVEC CACHE)
app.get('/products', async (req, res) => {
  const cacheKey = 'products:all';
  
  try {
    // 1. Vérifier le cache
    const cachedData = await redisClient.get(cacheKey);
    
    if (cachedData) {
      console.log('📦 Produits depuis le CACHE');
      return res.json({
        source: 'cache',
        data: JSON.parse(cachedData)
      });
    }
    
    // 2. Interroger PostgreSQL
    console.log('🗄️  Produits depuis PostgreSQL');
    const result = await pool.query(`
      SELECT 
        p.id,
        p.name,
        p.description,
        p.price,
        p.stock,
        c.name as category_name
      FROM products p
      LEFT JOIN categories c ON p.category_id = c.id
      ORDER BY p.id
    `);
    
    // 3. Stocker dans Redis (60 secondes)
    await redisClient.setEx(cacheKey, 60, JSON.stringify(result.rows));
    
    res.json({
      source: 'database',
      data: result.rows
    });
    
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

// GET /products/:id - Un produit (AVEC CACHE)
app.get('/products/:id', async (req, res) => {
  const { id } = req.params;
  const cacheKey = `products:${id}`;
  
  try {
    const cachedData = await redisClient.get(cacheKey);
    
    if (cachedData) {
      console.log(`📦 Produit ${id} depuis le CACHE`);
      return res.json({
        source: 'cache',
        data: JSON.parse(cachedData)
      });
    }
    
    console.log(`🗄️  Produit ${id} depuis PostgreSQL`);
    const result = await pool.query(`
      SELECT 
        p.id,
        p.name,
        p.description,
        p.price,
        p.stock,
        c.name as category_name
      FROM products p
      LEFT JOIN categories c ON p.category_id = c.id
      WHERE p.id = $1
    `, [id]);
    
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Produit non trouvé' });
    }
    
    await redisClient.setEx(cacheKey, 60, JSON.stringify(result.rows[0]));
    
    res.json({
      source: 'database',
      data: result.rows[0]
    });
    
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

// POST /products - Créer un produit (INVALIDE LE CACHE)
app.post('/products', async (req, res) => {
  try {
    const { name, description, price, stock, category_id } = req.body;
    
    if (!name || !price || !category_id) {
      return res.status(400).json({ 
        error: 'name, price et category_id requis' 
      });
    }
    
    const result = await pool.query(
      'INSERT INTO products (name, description, price, stock, category_id) VALUES ($1, $2, $3, $4, $5) RETURNING *',
      [name, description || null, price, stock || 0, category_id]
    );
    
    // Invalider le cache
    await redisClient.del('products:all');
    console.log('🗑️  Cache invalidé');
    
    res.status(201).json(result.rows[0]);
    
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

// DELETE /products/:id - Supprimer un produit (INVALIDE LE CACHE)
app.delete('/products/:id', async (req, res) => {
  try {
    const { id } = req.params;
    const result = await pool.query(
      'DELETE FROM products WHERE id = $1 RETURNING *',
      [id]
    );
    
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Produit non trouvé' });
    }
    
    // Invalider le cache
    await redisClient.del('products:all');
    await redisClient.del(`products:${id}`);
    console.log('🗑️  Cache invalidé');
    
    res.json({ 
      message: 'Produit supprimé', 
      product: result.rows[0] 
    });
    
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

// GET /categories - Lister les catégories
app.get('/categories', async (req, res) => {
  try {
    const result = await pool.query('SELECT * FROM categories ORDER BY id');
    res.json(result.rows);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.get('/', (req, res) => {
  res.json({ 
    message: 'Products API avec Redis Cache',
    endpoints: [
      'GET /products (avec cache)',
      'GET /products/:id (avec cache)',
      'POST /products',
      'DELETE /products/:id',
      'GET /categories'
    ]
  });
});
// ============================================
// ENDPOINT METRICS PROMETHEUS
// ============================================
app.get('/metrics', async (req, res) => {
  try {
    const result = await pool.query('SELECT COUNT(*) as count FROM products');
    activeProducts.set(parseInt(result.rows[0].count));
    
    res.set('Content-Type', register.contentType);
    res.end(await register.metrics());
  } catch (err) {
    console.error(err);
    res.status(500).end();
  }
});
const PORT = process.env.PORT || 3001;
app.listen(PORT, () => {
  console.log(`🚀 Products Service sur le port ${PORT}`);
});