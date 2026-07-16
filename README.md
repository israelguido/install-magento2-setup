# magento2-script-install

Script para instalar em uma máquina Ubuntu (22.04/24.04) limpa tudo que o
Magento 2.4.7 precisa para rodar, **exceto** banco de dados (MySQL/MariaDB) e
mecanismo de busca (Elasticsearch/OpenSearch) — instale esses dois
separadamente.

Instala e configura:

- PHP 8.3 + extensões exigidas pelo Magento
- Composer 2
- Node.js LTS + npm
- Redis
- Nginx (com vhost já no padrão recomendado pela Adobe)
- Um **usuário de deploy não-root** dedicado, dono da aplicação, com PHP-FPM
  rodando sob esse usuário e sudo restrito (apenas reload/restart de
  nginx/php-fpm)

## Uso rápido

```bash
curl -fsSL https://raw.githubusercontent.com/israelguido/install-magento2-setup/main/install-magento2-deps.sh -o install.sh
chmod +x install.sh
sudo ./install.sh \
  --domain loja.exemplo.com \
  --deploy-user magedeploy \
  --ssh-key "$(cat ~/.ssh/id_ed25519.pub)"
```

> Substitua `<SEU_USUARIO>/<SEU_REPO>` pelo caminho real do repositório no
> GitHub depois de publicá-lo.

## Opções

| Flag | Default | Descrição |
|---|---|---|
| `--domain <dominio>` | `magento.local` | Domínio do vhost Nginx |
| `--webroot <path>` | `/var/www/magento2` | Diretório raiz da aplicação |
| `--deploy-user <nome>` | `magedeploy` | Usuário não-root dono do deploy |
| `--ssh-key "<chave>"` | — | Conteúdo da chave pública SSH a autorizar |
| `--ssh-key-file <path>` | — | Caminho para um arquivo `.pub` |
| `--no-service-sudo` | — | Não conceder sudo de nginx/php-fpm ao deploy-user |
| `-h, --help` | — | Ajuda |

## Depois de rodar

Acesse a máquina como o usuário de deploy (login por senha fica desabilitado):

```bash
ssh magedeploy@<ip-da-maquina>
```

Ou, se estiver logado como root/outro sudoer na própria máquina:

```bash
sudo -u magedeploy -i
```

Clone/faça o deploy da aplicação Magento dentro de `--webroot`
(`/var/www/magento2` por padrão) — o diretório já está com dono
`<deploy-user>:www-data`.

Depois de instalar banco de dados e Elasticsearch/OpenSearch por conta
própria, rode o instalador do Magento normalmente:

```bash
cd /var/www/magento2
composer install
bin/magento setup:install --base-url=https://loja.exemplo.com \
  --db-host=<host> --db-name=<nome> --db-user=<user> --db-password=<senha> \
  --search-engine=elasticsearch7 --elasticsearch-host=<host-es> \
  --backend-frontname=admin \
  --admin-firstname=Admin --admin-lastname=Admin \
  --admin-email=admin@exemplo.com --admin-user=admin --admin-password=<senha> \
  --language=pt_BR --currency=BRL --timezone=America/Sao_Paulo \
  --use-rewrites=1
```

## Notas de segurança

- O usuário de deploy é criado **sem senha** (login SSH somente por chave
  pública). Se não passar `--ssh-key`/`--ssh-key-file`, configure o acesso
  manualmente depois.
- O sudo concedido ao usuário de deploy é restrito a
  `systemctl reload/restart nginx` e `systemctl reload/restart php8.3-fpm`,
  sem senha — nada além disso.
- Revise o script antes de rodar em produção (`cat install.sh` antes de
  `bash install.sh`), especialmente se baixado via `curl | bash` direto.
