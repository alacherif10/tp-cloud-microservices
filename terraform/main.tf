# ============================================
# PROVIDER DOCKER
# ============================================
terraform {
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
  }
}

provider "docker" {
  host = "npipe:////./pipe/docker_engine"  # Windows
  # host = "unix:///var/run/docker.sock"   # Linux/Mac
}

# ============================================
# VARIABLES
# ============================================
variable "postgres_user" {
  description = "PostgreSQL admin user"
  type        = string
  default     = "admin"
}

variable "postgres_password" {
  description = "PostgreSQL admin password"
  type        = string
  default     = "admin"
  sensitive   = true
}

variable "postgres_db" {
  description = "PostgreSQL database name"
  type        = string
  default     = "usersdb"
}

variable "app_user" {
  description = "PostgreSQL application user"
  type        = string
  default     = "app_user"
}

variable "app_password" {
  description = "PostgreSQL application password"
  type        = string
  default     = "admin"
  sensitive   = true
}

variable "users_replicas" {
  description = "Number of users-service replicas"
  type        = number
  default     = 3
}

# ============================================
# RÉSEAU DOCKER
# ============================================
resource "docker_network" "app_network" {
  name   = "terraform-app-network"
  driver = "bridge"
}

# ============================================
# VOLUMES DOCKER
# ============================================
resource "docker_volume" "postgres_data" {
  name = "terraform-postgres-data"
}

resource "docker_volume" "redis_data" {
  name = "terraform-redis-data"
}

resource "docker_volume" "prometheus_data" {
  name = "terraform-prometheus-data"
}

resource "docker_volume" "grafana_data" {
  name = "terraform-grafana-data"
}

# ============================================
# POSTGRESQL
# ============================================
resource "docker_image" "postgres" {
  name = "postgres:15"
}

resource "docker_container" "postgres" {
  name  = "terraform-postgres"
  image = docker_image.postgres.image_id

  ports {
    internal = 5432
    external = 5432
  }

  env = [
    "POSTGRES_USER=${var.postgres_user}",
    "POSTGRES_PASSWORD=${var.postgres_password}",
    "POSTGRES_DB=${var.postgres_db}"
  ]

  volumes {
    volume_name    = docker_volume.postgres_data.name
    container_path = "/var/lib/postgresql/data"
  }

  networks_advanced {
    name = docker_network.app_network.name
  }

  healthcheck {
    test     = ["CMD-SHELL", "pg_isready -U ${var.postgres_user} -d ${var.postgres_db}"]
    interval = "10s"
    timeout  = "5s"
    retries  = 5
  }
}

# ============================================
# REDIS
# ============================================
resource "docker_image" "redis" {
  name = "redis:7-alpine"
}

resource "docker_container" "redis" {
  name  = "terraform-redis"
  image = docker_image.redis.image_id

  ports {
    internal = 6379
    external = 6379
  }

  command = ["redis-server", "--appendonly", "yes"]

  volumes {
    volume_name    = docker_volume.redis_data.name
    container_path = "/data"
  }

  networks_advanced {
    name = docker_network.app_network.name
  }

  healthcheck {
    test     = ["CMD", "redis-cli", "ping"]
    interval = "10s"
    timeout  = "3s"
    retries  = 5
  }
}

# ============================================
# USERS SERVICE (IMAGE BUILD)
# ============================================
resource "docker_image" "users_service" {
  name = "users-service:terraform"
  
  build {
    context    = "../users-service"
    dockerfile = "Dockerfile"
  }
}

# ============================================
# USERS SERVICE (MULTIPLE REPLICAS)
# ============================================
resource "docker_container" "users_service" {
  count = var.users_replicas
  
  name  = "terraform-users-service-${count.index + 1}"
  image = docker_image.users_service.image_id

  env = [
    "DB_HOST=terraform-postgres",
    "DB_PORT=5432",
    "DB_USER=${var.app_user}",
    "DB_PASSWORD=${var.app_password}",
    "DB_NAME=${var.postgres_db}",
    "REDIS_HOST=terraform-redis",
    "REDIS_PORT=6379",
    "NODE_ENV=production",
    "API_RATE_LIMIT=100",
    "API_RATE_WINDOW=15"
  ]

  networks_advanced {
    name = docker_network.app_network.name
  }

  depends_on = [
    docker_container.postgres,
    docker_container.redis
  ]

  restart = "unless-stopped"
}

# ============================================
# PRODUCTS SERVICE
# ============================================
resource "docker_image" "products_service" {
  name = "products-service:terraform"
  
  build {
    context    = "../products-service"
    dockerfile = "Dockerfile"
  }
}

resource "docker_container" "products_service" {
  name  = "terraform-products-service"
  image = docker_image.products_service.image_id

  ports {
    internal = 3001
    external = 3001
  }

  env = [
    "DB_HOST=terraform-postgres",
    "DB_PORT=5432",
    "DB_USER=${var.app_user}",
    "DB_PASSWORD=${var.app_password}",
    "DB_NAME=${var.postgres_db}",
    "PORT=3001",
    "REDIS_HOST=terraform-redis",
    "REDIS_PORT=6379",
    "NODE_ENV=production"
  ]

  networks_advanced {
    name = docker_network.app_network.name
  }

  depends_on = [
    docker_container.postgres,
    docker_container.redis
  ]

  restart = "unless-stopped"
}

# ============================================
# NGINX API GATEWAY
# ============================================
resource "docker_image" "nginx" {
  name = "nginx:alpine"
}

resource "docker_container" "nginx" {
  name  = "terraform-nginx"
  image = docker_image.nginx.image_id

  ports {
    internal = 80
    external = 9000
  }

  upload {
    content = templatefile("${path.module}/nginx.conf.tpl", {
      users_service_name    = "terraform-users-service"
      products_service_name = "terraform-products-service"
    })
    file = "/etc/nginx/nginx.conf"
  }

  networks_advanced {
    name = docker_network.app_network.name
  }

  depends_on = [
    docker_container.users_service,
    docker_container.products_service
  ]

  restart = "unless-stopped"
}

# ============================================
# PROMETHEUS
# ============================================
resource "docker_image" "prometheus" {
  name = "prom/prometheus:latest"
}

resource "docker_container" "prometheus" {
  name  = "terraform-prometheus"
  image = docker_image.prometheus.image_id

  ports {
    internal = 9090
    external = 9090
  }

  command = [
    "--config.file=/etc/prometheus/prometheus.yml",
    "--storage.tsdb.path=/prometheus"
  ]

  upload {
    content = file("${path.module}/prometheus.yml")
    file    = "/etc/prometheus/prometheus.yml"
  }

  volumes {
    volume_name    = docker_volume.prometheus_data.name
    container_path = "/prometheus"
  }

  networks_advanced {
    name = docker_network.app_network.name
  }

  depends_on = [
    docker_container.users_service,
    docker_container.products_service
  ]

  restart = "unless-stopped"
}

# ============================================
# GRAFANA
# ============================================
resource "docker_image" "grafana" {
  name = "grafana/grafana:latest"
}

resource "docker_container" "grafana" {
  name  = "terraform-grafana"
  image = docker_image.grafana.image_id

  ports {
    internal = 3000
    external = 3030
  }

  env = [
    "GF_SECURITY_ADMIN_USER=admin",
    "GF_SECURITY_ADMIN_PASSWORD=admin",
    "GF_USERS_ALLOW_SIGN_UP=false"
  ]

  volumes {
    volume_name    = docker_volume.grafana_data.name
    container_path = "/var/lib/grafana"
  }

  networks_advanced {
    name = docker_network.app_network.name
  }

  depends_on = [
    docker_container.prometheus
  ]

  restart = "unless-stopped"
}

# ============================================
# OUTPUTS
# ============================================
output "api_gateway_url" {
  description = "URL de l'API Gateway"
  value       = "http://localhost:9000"
}

output "prometheus_url" {
  description = "URL de Prometheus"
  value       = "http://localhost:9090"
}

output "grafana_url" {
  description = "URL de Grafana"
  value       = "http://localhost:3030"
}

output "users_service_count" {
  description = "Nombre d'instances users-service"
  value       = var.users_replicas
}

output "network_name" {
  description = "Nom du réseau Docker"
  value       = docker_network.app_network.name
}