#!/bin/bash

# ==================================================
# n8n Production Installer (Nginx + SSL + Systemd)
# ==================================================

set -e

# -------------------------
# ROOT CHECK
# -------------------------
if [[ $EUID -ne 0 ]]; then
   echo "❌ Executa este script como root (sudo ./install-n8n.sh)"
   exit 1
fi

# -------------------------
# INPUTS
# -------------------------

read -p "Domínio (ex: n8n.exemplo.com): " DOMAIN
read -p "Email para Let's Encrypt: " EMAIL
read -p "Porta interna do n8n [5678]: " N8N_PORT
N8N_PORT=${N8N_PORT:-5678}

read -p "Utilizador system (default: n8n): " N8N_USER
N8N_USER=${N8N_USER:-n8n}

read -p "Username autenticação básica [admin]: " N8N_AUTH_USER
N8N_AUTH_USER=${N8N_AUTH_USER:-admin}

read -s -p "Password autenticação básica (deixa vazio para gerar automática): " N8N_AUTH_PASSWORD
echo ""

if [[ -z "$N8N_AUTH_PASSWORD" ]]; then
    N8N_AUTH_PASSWORD=$(openssl rand -base64 12)
    echo "🔐 Password gerada automaticamente: $N8N_AUTH_PASSWORD"
fi

# -------------------------
# VARIABLES
# -------------------------

N8N_HOME="/var/lib/$N8N_USER"
ENV_FILE="/etc/$N8N_USER.env"
SERVICE_FILE="/etc/systemd/system/$N8N_USER.service"
NGINX_CONF="/etc/nginx/conf.d/$N8N_USER.conf"

# -------------------------
# FIREWALL
# -------------------------

echo "🔥 Configurar firewall..."
dnf install -y firewalld
systemctl enable --now firewalld
firewall-cmd --permanent --add-service=http
firewall-cmd --permanent --add-service=https
firewall-cmd --reload

# -------------------------
# NODEJS 22
# -------------------------

echo "📦 Instalar Node.js 22..."
dnf install -y curl gcc-c++ make
curl -fsSL https://rpm.nodesource.com/setup_22.x | bash -
dnf install -y nodejs

# -------------------------
# USER SETUP
# -------------------------

if id "$N8N_USER" &>/dev/null; then
    echo "ℹ️ Utilizador já existe."
else
    echo "👤 Criar utilizador $N8N_USER..."
    useradd -r -s /sbin/nologin -d $N8N_HOME $N8N_USER
fi

mkdir -p "$N8N_HOME"
chown -R $N8N_USER:$N8N_USER "$N8N_HOME"

# -------------------------
# INSTALL N8N
# -------------------------

echo "🌐 Instalar n8n..."
npm install -g n8n

# -------------------------
# ENV FILE
# -------------------------

echo "🔐 Criar ficheiro de ambiente..."

cat > $ENV_FILE <<EOF
N8N_PORT=$N8N_PORT
N8N_HOST=0.0.0.0
N8N_PROTOCOL=https
N8N_EDITOR_BASE_URL=https://$DOMAIN
WEBHOOK_URL=https://$DOMAIN
N8N_BASIC_AUTH_ACTIVE=true
N8N_BASIC_AUTH_USER=$N8N_AUTH_USER
N8N_BASIC_AUTH_PASSWORD=$N8N_AUTH_PASSWORD
N8N_SECURE_COOKIE=true
NODE_ENV=production
DATA_FOLDER=$N8N_HOME
EOF

chown $N8N_USER:$N8N_USER $ENV_FILE
chmod 600 $ENV_FILE

# -------------------------
# SYSTEMD SERVICE
# -------------------------

echo "🛠 Criar serviço systemd..."

cat > $SERVICE_FILE <<EOF
[Unit]
Description=n8n automation tool
After=network.target

[Service]
Type=simple
EnvironmentFile=$ENV_FILE
User=$N8N_USER
ExecStart=$(which n8n)
WorkingDirectory=$N8N_HOME
Restart=always
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reexec
systemctl daemon-reload
systemctl enable --now $N8N_USER

# -------------------------
# NGINX
# -------------------------

echo "🌐 Instalar Nginx e Certbot..."
dnf install -y epel-release
dnf install -y nginx certbot python3-certbot-nginx
systemctl enable --now nginx

echo "🧾 Criar config Nginx..."

cat > $NGINX_CONF <<EOF
server {
    listen 80;
    server_name $DOMAIN;

    location / {
        proxy_pass http://127.0.0.1:$N8N_PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
    }
}
EOF

nginx -t
systemctl reload nginx

# -------------------------
# SSL
# -------------------------

echo "🔐 Obter certificado SSL..."
certbot --nginx --non-interactive --agree-tos -m $EMAIL -d $DOMAIN --redirect

# -------------------------
# SELINUX
# -------------------------

echo "🛡 Configurar SELinux..."
setsebool -P httpd_can_network_connect 1 || true

# -------------------------
# SSL RENEW TEST
# -------------------------

certbot renew --dry-run

# -------------------------
# DONE
# -------------------------

echo ""
echo "======================================"
echo "✅ n8n instalado com sucesso!"
echo "🌍 URL: https://$DOMAIN"
echo "👤 User: $N8N_AUTH_USER"
echo "🔐 Password: $N8N_AUTH_PASSWORD"
echo "======================================"
