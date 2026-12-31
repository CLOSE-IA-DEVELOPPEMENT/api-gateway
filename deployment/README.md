# Déploiement CloseIA sur VPS

Cette configuration vise un VPS Ubuntu 24.04, Docker Compose, le domaine `closeia.online`, PostgreSQL/pgvector et le stockage S3 déjà utilisés par les projets. Seul Caddy publie les ports 80/443. Le backend, RAG, Eureka et la gateway restent sur le réseau Docker privé.

Le parcours complet, y compris DNS, pare-feu, migrations et construction de l'application mobile, est décrit dans [`guide_deploiement_closeia.tex`](./guide_deploiement_closeia.tex).

## Dépôts et branches

Les cinq dépôts doivent être côte à côte dans `/opt/closeia` :

```text
/opt/closeia/
  api-gateway/       branche feature/hostinger-deployment
  closeia-backend/   branche feature/hostinger-deployment
  closeia-frontend/  branche feature/hostinger-deployment
  close-ia-rag/      branche feature/hostinger-deployment
  eureka-server/     branche feature/hostinger-deployment
```

Cette branche d'orchestration attend exactement cette disposition. Une fois les branches poussées, clonez chaque dépôt dans ce répertoire en sélectionnant la branche indiquée. Ne copiez pas de `.env` dans Git.

Depuis votre poste de développement, poussez la branche de déploiement dans chacun des cinq dépôts :

```bash
git -C api-gateway push -u origin feature/hostinger-deployment
git -C closeia-backend push -u origin feature/hostinger-deployment
git -C closeia-frontend push -u origin feature/hostinger-deployment
git -C close-ia-rag push -u origin feature/hostinger-deployment
git -C eureka-server push -u origin feature/hostinger-deployment
```

Après avoir installé Docker Engine et le plugin Compose sur Ubuntu, clonez les dépôts avec une clé SSH GitHub autorisée (ne mettez pas de jeton dans la commande) :

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
docker compose version
```

Le groupe Linux `docker` donne des privilèges équivalents à root. Si votre compte SSH n'est pas déjà autorisé à utiliser Docker, préfixez les commandes `docker compose` ci-dessous par `sudo` au lieu de l'ajouter automatiquement à ce groupe.

```bash
sudo mkdir -p /opt/closeia
sudo chown "$USER":"$USER" /opt/closeia
cd /opt/closeia
git clone --branch feature/hostinger-deployment git@github.com:CLOSE-IA-DEVELOPPEMENT/api-gateway.git
git clone --branch feature/hostinger-deployment git@github.com:CLOSE-IA-DEVELOPPEMENT/closeia-backend.git
git clone --branch feature/hostinger-deployment git@github.com:CLOSE-IA-DEVELOPPEMENT/closeia-frontend.git
git clone --branch feature/hostinger-deployment git@github.com:CLOSE-IA-DEVELOPPEMENT/close-ia-rag.git
git clone --branch feature/hostinger-deployment git@github.com:CLOSE-IA-DEVELOPPEMENT/eureka-server.git
```

## Avant le premier lancement

1. Dans la zone DNS du domaine, pointez les enregistrements A de `@` et `www` vers l'IP de votre VPS. Supprimez un éventuel AAAA si le VPS n'a pas d'IPv6 configurée. Conservez les enregistrements MX/TXT utilisés par votre messagerie.
2. Autorisez les ports entrants TCP 22, 80 et 443, et UDP 443 si HTTP/3 est souhaité, dans le pare-feu VPS. N'ouvrez pas 3000, 8000, 8080 ou 8761.
3. Vérifiez que rien n'écoute déjà sur les ports 80/443 (notamment Dokploy ou un autre reverse proxy). N'installez pas un second proxy utilisant ces ports.
4. Depuis le VPS, copiez `.env.example` vers `.env` dans ce dossier, puis complétez les informations PostgreSQL, stockage S3, OAuth Google, clés Google et administrateur. Les valeurs sont injectées uniquement dans les conteneurs qui en ont besoin.

```bash
cd /opt/closeia/api-gateway/deployment
cp .env.example .env
chmod 600 .env
openssl rand -hex 32
```

Utilisez une clé aléatoire distincte pour `JWT_SECRET` et `RAG_API_KEY`; la même valeur `RAG_API_KEY` est automatiquement passée au backend et à RAG. Remplacez les valeurs de démonstration. `SEED_ADMIN_EMAIL` et `SEED_ADMIN_PASSWORD` sont obligatoires pour démarrer le backend mais ne créent pas de compte tant que la commande de seed n'est pas lancée. Entourez les valeurs sensibles de guillemets simples dans `.env` si elles contiennent `$`, `#` ou des espaces. Conservez les secrets uniquement sur le VPS.

L'URL de base de données doit être joignable depuis le VPS et autoriser son adresse IP publique dans la liste réseau de votre fournisseur PostgreSQL. Le backend et RAG partagent cette base; les tables pgvector et le schéma RAG doivent être créés avant son usage. Pour les migrations RAG, exécutez le SQL versionné `close-ia-rag/migrations/001_rag_pgvector.sql` une fois sur la base de production, via le client SQL sécurisé de votre fournisseur.

Configurez l'origine OAuth Google `https://closeia.online` dans le client OAuth. Si l'authentification web utilise un secret client, configurez aussi `GOOGLE_CLIENT_SECRET`. L'envoi d'e-mails est désactivé par défaut. Pour l'activer, renseignez toutes les variables SMTP et `FRONTEND_URL` dans `.env`, puis ajoutez le fichier d'override aux commandes Compose avec `-f docker-compose.smtp.yml`.

## Vérifier et démarrer

Depuis `api-gateway/deployment` :

```bash
docker compose config --quiet
docker compose build
docker compose up -d
docker compose ps
docker compose logs -f --tail=100
```

Pour activer l'envoi d'e-mails, utilisez à la place :

```bash
docker compose -f docker-compose.yml -f docker-compose.smtp.yml config --quiet
docker compose -f docker-compose.yml -f docker-compose.smtp.yml up -d --build
```

Vérifiez `https://closeia.online` et `https://closeia.online/api/health`. Caddy obtiendra automatiquement le certificat TLS dès que le DNS pointe correctement vers le VPS et que les ports 80/443 sont accessibles.

Les migrations TypeORM du backend sont volontairement manuelles :

```bash
docker compose run --rm backend npm run migration:run:prod
```

Ne lancez `npm run seed:prod` que sur une base qui doit réellement recevoir les données initiales. Le seed crée les établissements et l'administrateur à partir de `SEED_ADMIN_EMAIL`/`SEED_ADMIN_PASSWORD`; vérifiez d'abord que le domaine de cet email figure dans les domaines d'établissement seedés.

## Antivirus des documents importés

Il est désactivé tant que `CLAMAV_HOST` est vide. Pour l'activer (environ 1,5 à 3 Go de mémoire) :

1. dans `.env`, mettre `COMPOSE_PROFILES=antivirus`, puis lancer `docker compose up -d --no-deps clamav` ;
2. attendre que `docker compose ps clamav` affiche `healthy` (le premier démarrage télécharge les signatures) ;
3. dans `.env`, mettre `CLAMAV_HOST=clamav`, puis lancer `docker compose up -d --no-build --no-deps backend`.

Une fois activé, un import est refusé si l'antivirus ne répond pas. Pour le désactiver, vider `CLAMAV_HOST` et relancer la commande de l'étape 3.

## Mise à jour et sauvegarde

Après avoir poussé les modifications nécessaires sur chaque branche, mettez à jour les cinq clones, puis reconstruisez et redémarrez :

```bash
docker compose build
docker compose up -d
docker compose ps
```

Avant une migration ou une mise à jour majeure, sauvegardez PostgreSQL et les objets S3 avec les mécanismes de votre fournisseur. Le volume `caddy_data` contient les certificats; ne le supprimez pas. `docker compose down` conserve les volumes, tandis que `docker compose down -v` efface les volumes et ne doit pas être utilisé pour une mise à jour normale.

## Application mobile

La configuration mobile n'est pas incluse dans cette pile Docker. Avant de générer l'APK de production, définissez son URL API sur `https://closeia.online/api`, configurez les origines Google OAuth adaptées au mobile et reconstruisez l'application.

## Déploiement automatique

Un push (ou une pull request fusionnée) sur `main` lance `.github/workflows/deploy.yml` du dépôt concerné : tests, envoi du code au VPS, construction de l'image, migrations (backend uniquement), redémarrage du service, puis contrôle de `/api/health`. En cas d'échec, la version précédente est rétablie ; les migrations déjà appliquées ne sont pas annulées. Le `.env` de production reste uniquement sur le VPS.

Installation, une fois : copier `deploy.sh` dans `/usr/local/sbin/closeia-deploy` (droits 755, propriétaire root), puis créer une clé SSH par dépôt. La clé publique va dans `/root/.ssh/authorized_keys`, limitée à son dépôt :

```text
restrict,command="/usr/local/sbin/closeia-deploy closeia-backend" ssh-ed25519 AAAA... github-closeia-backend
```

La clé privée va dans le secret GitHub Actions `VPS_SSH_KEY` du même dépôt. Une modification de `deploy.sh` doit être recopiée à la main sur le VPS. Une modification de `docker-compose.yml` ne redémarre automatiquement que la gateway et Caddy.
