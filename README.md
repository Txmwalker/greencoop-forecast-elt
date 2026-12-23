# GreenAndCoop – Forecast 2.0 : pipeline ELT de données météo

Pipeline ELT qui collecte des relevés de stations météo semi-professionnelles
(InfoClimat, Weather Underground), les charge dans PostgreSQL avec Airbyte puis
les transforme et les teste avec dbt, pour les modèles de prévision de demande.

## Structure

```
.
├── docker-compose.yml               PostgreSQL 17 (entrepôt local) + pgAdmin (client SQL)
├── docker/postgres/init/01-init.sh  rôles + schéma raw (exécuté à la 1re création du volume)
├── docker/pgadmin/servers.json      connexion à la base pré-enregistrée dans pgAdmin
├── docs/airbyte_configuration.md    paramètres des sources, destination et connexions Airbyte
├── docs/aws_configuration.md        compte AWS, bucket S3 des sources, accès en lecture d'Airbyte
├── sources/                         copie locale des fichiers déposés sur S3
├── dbt/                             projet dbt « greencoop_forecast » (+ profiles.yml sans secret)
│   ├── models/staging/              une table par source (InfoClimat, Weather Underground)
│   ├── models/intermediate/         sources réunies au même format, complétude et contrôles bloquants
│   ├── models/marts/                schéma en étoile : dim_weather_stations, dim_date, fct_weather_observations
│   │                                (contraintes et index) + quality/ : qualité par station et par jour
│   ├── tests/                       tests sur mesure (sources vides, périodes, vent, cohérence…)
│   ├── seeds/                       métadonnées des stations Weather Underground
│   └── macros/                      conversions d'unités, noms des schémas
├── docs/modele_donnees.md           couches, schéma en étoile, exemples de requêtes
├── docs/qualite_donnees.md          tests, anomalies corrigées, taux d'erreur, documentation dbt
├── docs/deploiement_aws.md          déploiement sur AWS : architecture, budget, tests, surveillance, suppression
├── docker/dbt/Dockerfile            image dbt, la même en local et sur AWS
├── infra/aws/                       infrastructure AWS (CloudFormation) et scripts pour la déployer et l'utiliser
├── scripts/dbt.ps1                  lance dbt avec les variables de .env
├── scripts/split_wunderground_excel.py  Excel Weather Underground → un CSV par feuille (sans perte)
├── scripts/fix-docker-sockets.ps1   dépannage Docker Desktop (voir plus bas)
├── docs/journal_de_bord.md          journal de bord du projet
├── docs/fiches_notions.md           explications des outils (Airbyte, dbt…)
├── .env.example                     modèle de configuration (copier en .env)
└── requirements.txt                 versions de dbt
```

## Démarrer l'environnement

Prérequis : Docker Desktop, Python 3.12, abctl (CLI d'installation d'Airbyte).

### 1. Configuration

Copier `.env.example` en `.env` et remplacer chaque `change-me` par un mot de passe.

### 2. PostgreSQL

```powershell
docker compose up -d --wait
```

### 3. Airbyte

Airbyte ne s'installe plus avec Docker Compose depuis sa v1.0 : l'outil officiel est
[abctl](https://docs.airbyte.com/platform/using-airbyte/getting-started/oss-quickstart),
qui fait tourner Airbyte dans un petit cluster Kubernetes (kind) à l'intérieur de Docker.

```powershell
abctl local install --low-resource-mode
```

```powershell
abctl local credentials
```

Interface : <http://localhost:8000>

### 4. dbt

Le venv est créé hors de OneDrive pour éviter de synchroniser des milliers de fichiers.

```powershell
py -3.12 -m venv $env:USERPROFILE\.venvs\greencoop-dbt
```

```powershell
& $env:USERPROFILE\.venvs\greencoop-dbt\Scripts\python.exe -m pip install -r requirements.txt
```

```powershell
.\scripts\dbt.ps1 debug
```

Installer les paquets dbt (`dbt_utils`), puis construire et tester tout le projet (seed, staging,
intermediate, marts). À lancer après chaque synchronisation Airbyte, en mettant d'abord à jour les
périodes attendues (`vars` de `dbt/dbt_project.yml`) si de nouveaux fichiers ont été livrés. Utiliser
`build` et non `run` : `run` ne lance pas les tests qui protègent les tables finales.

```powershell
.\scripts\dbt.ps1 deps
```

```powershell
.\scripts\dbt.ps1 build
```

La même chose dans le conteneur déployé sur AWS :

```powershell
docker compose run --rm --build dbt
```

Générer et afficher la documentation dbt (modèles, colonnes, tests, graphe de lineage), puis ouvrir
<http://localhost:8082> :

```powershell
.\scripts\dbt.ps1 docs generate
```

```powershell
.\scripts\dbt.ps1 docs serve --port 8082
```

### 5. Fichiers sources sur S3

Les fichiers sources sont déposés sur S3 (voir `docs/aws_configuration.md`). Les Excel Weather
Underground sont d'abord découpés en un CSV par feuille, car la date n'existe que dans le nom de la
feuille :

```powershell
& $env:USERPROFILE\.venvs\greencoop-dbt\Scripts\python.exe .\scripts\split_wunderground_excel.py
```

Puis déposer `sources/weather_underground/par_feuille/` dans `weather_underground/` du bucket, et
lancer les synchronisations dans Airbyte.

## Sur AWS

La même plateforme tourne sur AWS : base **RDS**, Airbyte sur **EC2**, dbt lancé tous les jours à 7 h par
**ECS**, logs et alertes dans **CloudWatch**, mots de passe dans **Secrets Manager**. Installation,
utilisation, coûts et suppression : [docs/deploiement_aws.md](docs/deploiement_aws.md).

```powershell
.\infra\aws\deploy.ps1 verifier
```

## Connexion à la base

| Paramètre | Depuis Windows (dbt, DBeaver…) | Depuis Airbyte |
|---|---|---|
| Hôte | `127.0.0.1` | `host.docker.internal` |
| Port | `5432` | `5432` |
| Base | `greencoop_weather` | `greencoop_weather` |

**Client SQL** : pgAdmin sur <http://localhost:5050>, sans écran de connexion (accessible
uniquement depuis ce PC). Le serveur « GreenAndCoop (local) » est déjà enregistré ; au premier
clic, saisir le mot de passe `POSTGRES_ADMIN_PASSWORD` de `.env`.

Utiliser `127.0.0.1` plutôt que `localhost` : sous Windows, `localhost` tente d'abord
IPv6 et ajoute environ 2 s à chaque connexion.

| Rôle | Usage | Droits |
|---|---|---|
| `greencoop_admin` | administration | superutilisateur |
| `airbyte_loader` | ingestion Airbyte | propriétaire de `raw`, peut créer des schémas |
| `dbt_transformer` | transformations dbt | lit les tables d'Airbyte, crée ses propres schémas |
| `ds_reader` | Data Scientists / SageMaker | lecture seule sur les objets créés par dbt (à utiliser sur `marts`) |

Les tables à exploiter sont dans le schéma `marts` : voir [docs/modele_donnees.md](docs/modele_donnees.md).

Les mots de passe sont dans `.env` (jamais versionné).

## Dépannage

**`abctl` n'est pas reconnu** juste après l'installation : le terminal a été ouvert avant
l'ajout d'abctl au PATH. Recharger le PATH dans ce terminal :

```powershell
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
```

**Docker Desktop plante au démarrage** avec
`remove ...\dockerInference: The file cannot be accessed by the system` (ou `engine.sock`) :
après un arrêt brutal, des sockets Unix périmés restent sur le disque et Windows ne sait
pas les supprimer. Fermer Docker Desktop puis :

```powershell
.\scripts\fix-docker-sockets.ps1
```
