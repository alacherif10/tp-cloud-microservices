events {
    worker_connections 1024;
}

http {
    upstream users_backend {
        server ${users_service_name}-1:3000;
        server ${users_service_name}-2:3000;
        server ${users_service_name}-3:3000;
    }

    upstream products_backend {
        server ${products_service_name}:3001;
    }

    server {
        listen 80;

        location = / {
            default_type application/json;
            return 200 '{"message":"API Gateway Terraform","version":"2.0"}';
        }

        location /api/users {
            proxy_pass http://users_backend/users;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
        }

        location ~ ^/api/users/([0-9]+)$ {
            proxy_pass http://users_backend/users/$1;
        }

        location /api/products {
            proxy_pass http://products_backend/products;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
        }

        location ~ ^/api/products/([0-9]+)$ {
            proxy_pass http://products_backend/products/$1;
        }

        location /api/categories {
            proxy_pass http://products_backend/categories;
        }

        location /api/roles {
            proxy_pass http://users_backend/roles;
        }
    }
}