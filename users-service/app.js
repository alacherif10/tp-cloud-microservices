const express = require('express');
const { Pool } = require('pg');
const bodyParser = require('body-parser');
const redis = require('redis');
const promClient = require('prom-client');
const rateLimit = require('express-rate-limit');
const helmet = require('helmet');
const cors = require('cors');
const validator = require('validator');

const app = express();

// ============================================
// SÉCURITÉ : HELMET (Headers sécurisés)
// ============================================
app.use(helmet());

// ============================================
// SÉCURITÉ : CORS
// ============================================
const corsOptions = {
  origin: process.env.ALLOWED_ORIGINS ? process.env.ALLOWED_ORIGINS.split(',') : ['http://localhost:8081'],
  methods: ['GET', 'POST', 'PUT', 'DELETE'],
  allowedHeaders: ['Content-Type', 'Authorization'],
  credentials: true,
  maxAge: 86400
};
app.use(cors(corsOptions));

// ============================================
// SÉCURITÉ : RATE LIMITING
// ============================================
const limiter = rateLimit({
  windowMs: parseInt(process.env.API_RATE_WINDOW || 15) * 60 * 1000,
  max: parseInt(process.env.API_RATE_LIMIT || 100),
  message: {
    error: 'Trop de requêtes depuis cette IP, veuillez réessayer plus tard.',
    retryAfter: '15 minutes'
  },
  standardHeaders: true,
  legacyHeaders: false,
});

app.use('/users', limiter);

// ============================================
// MIDDLEWARE : LOGS DE SÉCURITÉ
// ============================================
app.use((req, res, next) => {
  const timestamp = new Date().toISOString();
  const ip = req.ip || req.connection.remoteAddress;
  const method = req.method;
  const path = req.path;
  
  console.log(`[SECURITY LOG] ${timestamp} | IP: ${ip} | ${method} ${path}`);
  
  if (req.body && JSON.stringify(req.body).length > 10000) {
    console.warn(`[SECURITY ALERT] Payload trop large depuis ${ip}`);
  }
  
  next();
});

app.use(bodyParser.json({ limit: '10kb' }));

// ============================================
// FONCTION : VALIDATION DES ENTRÉES
// ============================================
function validateUserInput(name, email, password) {
  const errors = [];
  
  if (!name || name.trim().length < 2) {
    errors.push('Le nom doit contenir au moins 2 caractères');
  }
  if (name && name.length > 100) {
    errors.push('Le nom ne peut pas dépasser 100 caractères');
  }
  if (name && !/^[a-zA-ZÀ-ÿ\s\-']+$/.test(name)) {
    errors.push('Le nom contient des caractères invalides');
  }
  
  if (!email || !validator.isEmail(email)) {
    errors.push('Email invalide');
  }
  if (email && email.length > 100) {
    errors.push('Email trop long');
  }
  
  if (password) {
    if (password.length < 8) {
      errors.push('Le mot de passe doit contenir au moins 8 caractères');
    }
    if (password.length > 255) {
      errors.push('Le mot de passe est trop long');
    }
    if (!/[A-Z]/.test(password)) {
      errors.push('Le mot de passe doit contenir au moins une majuscule');
    }
    if (!/[a-z]/.test(password)) {
      errors.push('Le mot de passe doit contenir au moins une minuscule');
    }
    if (!/[0-9]/.test(password)) {
      errors.push('Le mot de passe doit contenir au moins un chiffre');
    }
  }
  
  return errors;
}

function sanitizeInput(str) {
  if (!str) return str;
  return validator.escape(str.trim());
}

// ============================================
// CONFIGURATION PROMETHEUS
// ============================================
const register = new promClient.Registry();

promClient.collectDefaultMetrics({ register });

const httpRequestsTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'Nombre total de requêtes HTTP',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register]
});

const httpRequestDuration = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Durée des requêtes HTTP en secondes',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
  buckets: [0.1, 0.5, 1, 2, 5]
});

const activeUsers = new promClient.Gauge({
  name: 'active_users_total',
  help: 'Nombre total d\'utilisateurs actifs',
  registers: [register]
});

app.use((req, res, next) => {
  const start = Date.now();
  
  res.on('finish', () => {
    const duration = (Date.now() - start) / 1000;
    const route = req.route?.path || req.path;
    
    httpRequestsTotal.labels(req.method, route, res.statusCode).inc();
    httpRequestDuration.labels(req.method, route, res.statusCode).observe(duration);
  });
  
  next();
});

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
// ROUTES API
// ============================================

app.get('/users', async (req, res) => {
  const cacheKey = 'users:all';
  
  try {
    const cachedData = await redisClient.get(cacheKey);
    
    if (cachedData) {
      console.log('📦 Données depuis le CACHE Redis');
      return res.json({
        source: 'cache',
        data: JSON.parse(cachedData)
      });
    }
    
    console.log('🗄️  Données depuis PostgreSQL');
    const result = await pool.query(`
      SELECT 
        u.id,
        u.name,
        u.email,
        r.name as role_name,
        r.description as role_description,
        u.created_at
      FROM users u
      LEFT JOIN roles r ON u.role_id = r.id
      ORDER BY u.id
    `);
    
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

app.get('/users/:id', async (req, res) => {
  const { id } = req.params;
  const cacheKey = `users:${id}`;
  
  try {
    const cachedData = await redisClient.get(cacheKey);
    
    if (cachedData) {
      console.log(`📦 User ${id} depuis le CACHE`);
      return res.json({
        source: 'cache',
        data: JSON.parse(cachedData)
      });
    }
    
    console.log(`🗄️  User ${id} depuis PostgreSQL`);
    const result = await pool.query(`
      SELECT 
        u.id,
        u.name,
        u.email,
        r.id as role_id,
        r.name as role_name,
        r.description as role_description,
        u.created_at
      FROM users u
      LEFT JOIN roles r ON u.role_id = r.id
      WHERE u.id = $1
    `, [id]);
    
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Utilisateur non trouvé' });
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

app.post('/users', async (req, res) => {
  try {
    let { name, email, password, role_id } = req.body;
    
    const validationErrors = validateUserInput(name, email, password);
    if (validationErrors.length > 0) {
      console.warn(`[SECURITY] Validation échouée: ${validationErrors.join(', ')}`);
      return res.status(400).json({ 
        error: 'Données invalides',
        details: validationErrors
      });
    }
    
    name = sanitizeInput(name);
    email = validator.normalizeEmail(email);
    
    if (role_id && (isNaN(role_id) || role_id < 1 || role_id > 3)) {
      return res.status(400).json({ error: 'role_id invalide' });
    }
    
    const result = await pool.query(
      `INSERT INTO users (name, email, password, role_id) 
       VALUES ($1, $2, $3, $4) 
       RETURNING id, name, email, role_id, created_at`,
      [name, email, password, role_id || 2]
    );
    
    await redisClient.del('users:all');
    console.log('🗑️  Cache invalidé');
    
    res.status(201).json(result.rows[0]);
    
  } catch (err) {
    if (err.code === '23505') {
      return res.status(409).json({ error: 'Email déjà existant' });
    }
    console.error('[ERROR]', err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.delete('/users/:id', async (req, res) => {
  try {
    const { id } = req.params;
    const result = await pool.query(
      'DELETE FROM users WHERE id = $1 RETURNING id, name, email',
      [id]
    );
    
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Utilisateur non trouvé' });
    }
    
    await redisClient.del('users:all');
    await redisClient.del(`users:${id}`);
    console.log('🗑️  Cache invalidé');
    
    res.json({ 
      message: 'Utilisateur supprimé', 
      user: result.rows[0] 
    });
    
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.get('/roles', async (req, res) => {
  try {
    const result = await pool.query('SELECT * FROM roles ORDER BY id');
    res.json(result.rows);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.get('/cache/stats', async (req, res) => {
  try {
    const keys = await redisClient.keys('users:*');
    res.json({
      cached_keys: keys.length,
      keys: keys
    });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.delete('/cache/clear', async (req, res) => {
  try {
    await redisClient.flushAll();
    res.json({ message: 'Cache vidé' });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Erreur serveur' });
  }
});

app.get('/', (req, res) => {
  res.json({ 
    message: 'Users API Sécurisé avec Redis Cache',
    version: '2.0',
    endpoints: [
      'GET /users',
      'GET /users/:id',
      'POST /users',
      'DELETE /users/:id',
      'GET /roles',
      'GET /cache/stats',
      'DELETE /cache/clear',
      'GET /metrics'
    ]
  });
});

app.get('/metrics', async (req, res) => {
  try {
    const result = await pool.query('SELECT COUNT(*) as count FROM users');
    activeUsers.set(parseInt(result.rows[0].count));
    
    res.set('Content-Type', register.contentType);
    res.end(await register.metrics());
  } catch (err) {
    console.error(err);
    res.status(500).end();
  }
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
  console.log(`🚀 Users Service sur le port ${PORT}`);
});