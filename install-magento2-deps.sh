#!/usr/bin/env bash
#
# install-magento2-deps.sh
#
# Instala todos os pré-requisitos de sistema para rodar o Magento 2.4.7,
# EXCETO banco de dados (MySQL/MariaDB) e mecanismo de busca (Elasticsearch/OpenSearch).
#
# Inclui: PHP 8.3 + extensões, Composer 2, Nginx (com vhost pronto para
# Magento), Redis, Node.js LTS + npm, e um usuário de deploy dedicado
# (não-root) dono da aplicação, com PHP-FPM rodando sob esse usuário.
#
# Suporta: Ubuntu 22.04 e 24.04
#
# Uso:
#   sudo ./install-magento2-deps.sh \
#     --domain loja.exemplo.com \
#     --webroot /var/www/magento2 \
#     --deploy-user magedeploy \
#     --ssh-key "ssh-ed25519 AAAA... usuario@maquina"
#
# Ou baixando direto do GitHub:
#   curl -fsSL https://raw.githubusercontent.com/<ORG>/<REPO>/main/install-magento2-deps.sh -o install.sh
#   chmod +x install.sh
#   sudo ./install.sh --domain loja.exemplo.com --ssh-key "$(cat ~/.ssh/id_ed25519.pub)"
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults / configuração
# ---------------------------------------------------------------------------
PHP_VERSION="8.3"
DOMAIN="magento.local"
WEBROOT="/var/www/magento2"
DEPLOY_USER="magedeploy"
SSH_PUBKEY=""
SSH_PUBKEY_FILE=""
GRANT_SERVICE_SUDO="yes"

PHP_FPM_POOL="/etc/php/${PHP_VERSION}/fpm/pool.d/www.conf"
PHP_INI_FPM="/etc/php/${PHP_VERSION}/fpm/php.ini"
PHP_INI_CLI="/etc/php/${PHP_VERSION}/cli/php.ini"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$1"; }
warn() { printf '\033[1;33mAVISO: %s\033[0m\n' "$1" >&2; }
die() { printf '\033[1;31mERRO: %s\033[0m\n' "$1" >&2; exit 1; }

usage() {
  cat <<EOF
Uso: sudo $0 [opções]

Opções:
  --domain <dominio>          Domínio do vhost Nginx (default: ${DOMAIN})
  --webroot <path>            Diretório raiz da aplicação Magento (default: ${WEBROOT})
  --deploy-user <nome>        Usuário de sistema não-root dono do deploy (default: ${DEPLOY_USER})
  --ssh-key "<chave>"         Chave pública SSH (conteúdo) autorizada para o deploy-user
  --ssh-key-file <path>       Caminho para arquivo .pub com a chave pública
  --no-service-sudo           Não conceder sudo (nginx/php-fpm) ao deploy-user
  -h, --help                  Mostra esta ajuda
EOF
}

# ---------------------------------------------------------------------------
# Parse de argumentos
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --webroot) WEBROOT="$2"; shift 2 ;;
    --deploy-user) DEPLOY_USER="$2"; shift 2 ;;
    --ssh-key) SSH_PUBKEY="$2"; shift 2 ;;
    --ssh-key-file) SSH_PUBKEY_FILE="$2"; shift 2 ;;
    --no-service-sudo) GRANT_SERVICE_SUDO="no"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Opção desconhecida: $1 (use --help)" ;;
  esac
done

[[ "$EUID" -eq 0 ]] || die "Execute este script como root (sudo)."

. /etc/os-release
[[ "$ID" == "ubuntu" ]] || die "Este script suporta apenas Ubuntu 22.04/24.04. Detectado: $ID $VERSION_ID"
case "$VERSION_ID" in
  22.04|24.04) ;;
  *) die "Versão do Ubuntu não suportada: $VERSION_ID (suportado: 22.04, 24.04)" ;;
esac

if [[ -n "$SSH_PUBKEY_FILE" ]]; then
  [[ -f "$SSH_PUBKEY_FILE" ]] || die "Arquivo de chave pública não encontrado: $SSH_PUBKEY_FILE"
  SSH_PUBKEY="$(cat "$SSH_PUBKEY_FILE")"
fi

export DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------------------
# Pacotes base
# ---------------------------------------------------------------------------
log "Atualizando índice de pacotes e instalando dependências base"
apt-get update -y
apt-get install -y software-properties-common ca-certificates curl gnupg lsb-release apt-transport-https unzip git cron

# ---------------------------------------------------------------------------
# PHP 8.3 (repositório ondrej/php) + extensões exigidas pelo Magento 2.4.7
# ---------------------------------------------------------------------------
log "Adicionando repositório PHP (ondrej/php) e instalando PHP ${PHP_VERSION}"
add-apt-repository -y ppa:ondrej/php
apt-get update -y

apt-get install -y \
  "php${PHP_VERSION}-fpm" \
  "php${PHP_VERSION}-cli" \
  "php${PHP_VERSION}-common" \
  "php${PHP_VERSION}-bcmath" \
  "php${PHP_VERSION}-bz2" \
  "php${PHP_VERSION}-curl" \
  "php${PHP_VERSION}-gd" \
  "php${PHP_VERSION}-intl" \
  "php${PHP_VERSION}-mbstring" \
  "php${PHP_VERSION}-mysql" \
  "php${PHP_VERSION}-soap" \
  "php${PHP_VERSION}-xml" \
  "php${PHP_VERSION}-xsl" \
  "php${PHP_VERSION}-zip" \
  "php${PHP_VERSION}-opcache" \
  "php${PHP_VERSION}-readline" \
  "php${PHP_VERSION}-imagick"

# ---------------------------------------------------------------------------
# Ajustes recomendados de php.ini (FPM e CLI)
# ---------------------------------------------------------------------------
log "Ajustando php.ini (memory_limit, timeouts, opcache) para FPM e CLI"
for INI in "$PHP_INI_FPM" "$PHP_INI_CLI"; do
  sed -i \
    -e 's/^memory_limit\s*=.*/memory_limit = 2G/' \
    -e 's/^max_execution_time\s*=.*/max_execution_time = 1800/' \
    -e 's/^zlib.output_compression\s*=.*/zlib.output_compression = On/' \
    "$INI"

  grep -q '^opcache.enable=' "$INI" && sed -i 's/^opcache.enable=.*/opcache.enable=1/' "$INI" || echo 'opcache.enable=1' >> "$INI"
  grep -q '^opcache.enable_cli=' "$INI" && sed -i 's/^opcache.enable_cli=.*/opcache.enable_cli=1/' "$INI" || echo 'opcache.enable_cli=1' >> "$INI"
  grep -q '^opcache.memory_consumption=' "$INI" && sed -i 's/^opcache.memory_consumption=.*/opcache.memory_consumption=512/' "$INI" || echo 'opcache.memory_consumption=512' >> "$INI"
  grep -q '^opcache.max_accelerated_files=' "$INI" && sed -i 's/^opcache.max_accelerated_files=.*/opcache.max_accelerated_files=60000/' "$INI" || echo 'opcache.max_accelerated_files=60000' >> "$INI"
  grep -q '^opcache.validate_timestamps=' "$INI" && sed -i 's/^opcache.validate_timestamps=.*/opcache.validate_timestamps=1/' "$INI" || echo 'opcache.validate_timestamps=1' >> "$INI"
done

# ---------------------------------------------------------------------------
# Usuário de deploy (não-root)
# ---------------------------------------------------------------------------
log "Configurando usuário de deploy '${DEPLOY_USER}'"
if ! id "$DEPLOY_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --comment "Magento deploy user" "$DEPLOY_USER"
else
  log "Usuário '${DEPLOY_USER}' já existe, pulando criação."
fi

# Login por senha desabilitado; acesso só via chave SSH (ou 'sudo -u <user>')
passwd -l "$DEPLOY_USER" >/dev/null

DEPLOY_HOME="$(eval echo "~${DEPLOY_USER}")"
if [[ -n "$SSH_PUBKEY" ]]; then
  install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "${DEPLOY_HOME}/.ssh"
  AUTH_KEYS="${DEPLOY_HOME}/.ssh/authorized_keys"
  touch "$AUTH_KEYS"
  grep -qxF "$SSH_PUBKEY" "$AUTH_KEYS" || echo "$SSH_PUBKEY" >> "$AUTH_KEYS"
  chmod 600 "$AUTH_KEYS"
  chown "$DEPLOY_USER":"$DEPLOY_USER" "$AUTH_KEYS"
  log "Chave pública SSH instalada para '${DEPLOY_USER}'."
else
  warn "Nenhuma chave SSH informada (--ssh-key / --ssh-key-file). Configure o acesso manualmente depois com: sudo -u ${DEPLOY_USER} -i"
fi

# www-data (Nginx) precisa ler/escrever junto com o deploy user
usermod -aG www-data "$DEPLOY_USER"

# sudo restrito para reiniciar apenas nginx e php-fpm, sem senha
if [[ "$GRANT_SERVICE_SUDO" == "yes" ]]; then
  log "Concedendo sudo restrito (nginx/php-fpm) para '${DEPLOY_USER}'"
  SUDOERS_FILE="/etc/sudoers.d/${DEPLOY_USER}-services"
  cat > "$SUDOERS_FILE" <<SUDO_EOF
${DEPLOY_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl reload nginx, /usr/bin/systemctl restart nginx, /usr/bin/systemctl restart php${PHP_VERSION}-fpm, /usr/bin/systemctl reload php${PHP_VERSION}-fpm
SUDO_EOF
  chmod 440 "$SUDOERS_FILE"
  visudo -c -f "$SUDOERS_FILE" || die "Arquivo sudoers inválido: $SUDOERS_FILE"
fi

# ---------------------------------------------------------------------------
# PHP-FPM: pool roda como o usuário de deploy, socket compartilhado com www-data
# ---------------------------------------------------------------------------
log "Configurando pool PHP-FPM para rodar como '${DEPLOY_USER}'"
sed -i \
  -e "s/^user = .*/user = ${DEPLOY_USER}/" \
  -e "s/^group = .*/group = www-data/" \
  -e "s/^listen.owner = .*/listen.owner = ${DEPLOY_USER}/" \
  -e "s/^listen.group = .*/listen.group = www-data/" \
  -e "s/^listen.mode = .*/listen.mode = 0660/" \
  "$PHP_FPM_POOL"

systemctl enable "php${PHP_VERSION}-fpm"
systemctl restart "php${PHP_VERSION}-fpm"

# ---------------------------------------------------------------------------
# Composer 2
# ---------------------------------------------------------------------------
log "Instalando Composer 2"
if ! command -v composer >/dev/null 2>&1; then
  EXPECTED_SIG="$(curl -fsSL https://composer.github.io/installer.sig)"
  curl -fsSL -o /tmp/composer-setup.php https://getcomposer.org/installer
  ACTUAL_SIG="$(php -r "echo hash_file('sha384', '/tmp/composer-setup.php');")"
  [[ "$EXPECTED_SIG" == "$ACTUAL_SIG" ]] || die "Assinatura do instalador do Composer inválida."
  php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer
  rm -f /tmp/composer-setup.php
else
  log "Composer já instalado, pulando."
fi

# ---------------------------------------------------------------------------
# Node.js LTS + npm
# ---------------------------------------------------------------------------
log "Instalando Node.js LTS + npm"
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_lts.x | bash -
  apt-get install -y nodejs
else
  log "Node.js já instalado, pulando."
fi

# ---------------------------------------------------------------------------
# Redis
# ---------------------------------------------------------------------------
log "Instalando Redis"
apt-get install -y redis-server "php${PHP_VERSION}-redis"
sed -i 's/^supervised no/supervised systemd/' /etc/redis/redis.conf || true
systemctl enable redis-server
systemctl restart redis-server

# ---------------------------------------------------------------------------
# Nginx + vhost para Magento
# ---------------------------------------------------------------------------
log "Instalando Nginx"
apt-get install -y nginx

mkdir -p "$WEBROOT/pub"
chown -R "${DEPLOY_USER}:www-data" "$WEBROOT"
find "$WEBROOT" -type d -exec chmod 2775 {} \;
find "$WEBROOT" -type f -exec chmod 0664 {} \;

log "Criando virtual host Nginx para ${DOMAIN}"
cat > "/etc/nginx/sites-available/${DOMAIN}.conf" <<NGINX_EOF
upstream fastcgi_backend {
    server unix:/run/php/php${PHP_VERSION}-fpm.sock;
}

server {
    listen 80;
    server_name ${DOMAIN};
    set \$MAGE_ROOT ${WEBROOT};
    set \$MAGE_MODE developer;

    root \$MAGE_ROOT/pub;
    index index.php;
    autoindex off;
    charset UTF-8;
    error_page 404 403 = /errors/404.php;

    location /static/ {
        expires max;
        location ~ ^/static/version\d*/(.*)\$ {
            try_files /\$1 /\$1/ /static.php?resource=\$1;
        }
        try_files \$uri /static.php?resource=\$uri;
        add_header Cache-Control "public";
        add_header X-Frame-Options "SAMEORIGIN";
    }

    location /media/ {
        try_files \$uri \$uri/ /get.php?\$args;
        location ~* \.(ico|jpg|jpeg|png|gif|svg|webp)\$ { add_header Cache-Control "public"; expires +1y; try_files \$uri \$uri/ /get.php?\$args; }
        location ~* \.(css|js)\$ { add_header Cache-Control "no-store"; expires off; try_files \$uri \$uri/ /get.php?\$args; }
        location ~ ^/media/theme_customization/.*\.xml\$ { deny all; }
        location ~* \.(ht|git|svn) { deny all; }
    }

    location /media/customer/ { deny all; }
    location /media/downloadable/ { deny all; }
    location /media/import/ { deny all; }
    location /media/custom_options/ { deny all; }

    location /errors/ { location ~* \.xml\$ { deny all; } }

    location /. { return 404; }
    location ~ (^|/)\. { return 404; }

    location / { try_files \$uri \$uri/ /index.php\$is_args\$args; }

    location ~ ^/(index|get|static|errors/report|errors/404|errors/503|health_check)\.php\$ {
        try_files \$uri =404;
        fastcgi_pass fastcgi_backend;
        fastcgi_buffers 1024 4k;
        fastcgi_read_timeout 600s;
        fastcgi_connect_timeout 600s;
        fastcgi_index index.php;
        fastcgi_param PHP_FLAG "session.auto_start=off \n suhosin.session.cryptua=off";
        fastcgi_param PHP_VALUE "memory_limit=2G \n max_execution_time=1800";
        fastcgi_param MAGE_MODE \$MAGE_MODE;
        fastcgi_split_path_info ^(.+\.php)(/.+)\$;
        fastcgi_param PATH_INFO \$fastcgi_path_info;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        include fastcgi_params;
    }

    location ~ (\.php\$|\.phtml\$) { return 404; }

    gzip on;
    gzip_disable "msie6";
    gzip_comp_level 6;
    gzip_min_length 1100;
    gzip_buffers 16 8k;
    gzip_proxied any;
    gzip_types text/plain text/css text/xml application/json application/javascript application/rss+xml application/atom+xml image/svg+xml;
    gzip_vary on;
}
NGINX_EOF

ln -sf "/etc/nginx/sites-available/${DOMAIN}.conf" "/etc/nginx/sites-enabled/${DOMAIN}.conf"
[[ -f /etc/nginx/sites-enabled/default ]] && rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl enable nginx
systemctl restart nginx

# ---------------------------------------------------------------------------
# Cron do usuário de deploy (necessário para os cron jobs do Magento)
# ---------------------------------------------------------------------------
systemctl enable cron
systemctl restart cron
crontab -u "$DEPLOY_USER" -l >/tmp/${DEPLOY_USER}-cron.bak 2>/dev/null || true

# ---------------------------------------------------------------------------
# Resumo
# ---------------------------------------------------------------------------
log "Instalação concluída"
echo "PHP:         $(php -v | head -n1)"
echo "Composer:    $(composer --version)"
echo "Node:        $(node -v)"
echo "npm:         $(npm -v)"
echo "Nginx:       $(nginx -v 2>&1)"
echo "Redis:       $(redis-cli --version)"
echo
echo "Usuário de deploy: ${DEPLOY_USER} (login por senha desabilitado)"
echo "Webroot configurado em: ${WEBROOT} (dono: ${DEPLOY_USER}:www-data)"
echo "Vhost Nginx criado para: ${DOMAIN}"
[[ "$GRANT_SERVICE_SUDO" == "yes" ]] && echo "Sudo sem senha liberado para: reload/restart nginx e php${PHP_VERSION}-fpm"
echo
echo "Próximos passos: acesse como '${DEPLOY_USER}' (via SSH key ou 'sudo -u ${DEPLOY_USER} -i')"
echo "e clone/faça deploy da aplicação Magento em ${WEBROOT}."
echo
echo "NÃO instalado (proposital): banco de dados (MySQL/MariaDB) e mecanismo de busca (Elasticsearch/OpenSearch)."
echo "Instale-os separadamente antes de rodar 'bin/magento setup:install'."
