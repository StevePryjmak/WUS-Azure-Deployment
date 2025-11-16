sudo tee /etc/nginx/sites-available/petclinic.conf > /dev/null <<'EOF'
upstream backend_write {
    server ${BACKEND_WRITE_IP}:8080;  # backend write + master DB
}

upstream backend_read {
    server ${BACKEND_READ_IP}:8081;   # backend read + slave DB
}

# Map HTTP method to upstream
map $request_method $backend {
    default         http://backend_write;
    GET             http://backend_read;
}

server {
    listen 80;
    server_name _;

    root /var/www/petclinic;
    index index.html;

    # API proxy
    location /petclinic/api/ {
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;

        proxy_pass $backend$request_uri;

        proxy_connect_timeout 60s;
        proxy_send_timeout 60s;
        proxy_read_timeout 60s;
    }

    # Angular frontend fallback
    location /petclinic/ {
        try_files $uri $uri/ /index.html;
    }
}
EOF


sudo mkdir -p /var/www/petclinic &&
sudo rm -rf /var/www/petclinic/* &&
sudo cp -r /home/azureuser/spring-petclinic-angular/dist/* /var/www/petclinic/ &&
sudo chown -R www-data:www-data /var/www/petclinic &&
sudo chmod -R 755 /var/www/petclinic


sudo rm -f /etc/nginx/sites-enabled/default || true
sudo ln -sf /etc/nginx/sites-available/petclinic.conf /etc/nginx/sites-enabled/petclinic.conf
sudo nginx -t
sudo systemctl restart nginx
sudo ls -l /var/www/petclinic