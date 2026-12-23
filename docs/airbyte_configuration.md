# Configuration Airbyte – Forecast 2.0

Paramètres des connecteurs et des connexions Airbyte du projet, dans l'ordre où on les crée.
Interface : <http://localhost:8000> (identifiants : `abctl local credentials`).

Versions : Airbyte 2.6.0 (abctl), source **File** 0.6.x, destination **Postgres** 3.0.x.

## 1. Destination PostgreSQL

Menu **Destinations** → **New destination** → **Postgres**.

| Champ | Valeur | Pourquoi |
|---|---|---|
| Destination name | `PostgreSQL GreenAndCoop - raw` | |
| Host | `host.docker.internal` | Airbyte tourne dans Docker : `localhost` désignerait son propre conteneur |
| Port | `5432` | |
| DB Name | `greencoop_weather` | |
| Default Schema | `raw` | toutes les tables brutes arrivent dans le schéma `raw` |
| User | `airbyte_loader` | rôle dédié à l'ingestion, propriétaire de `raw` |
| Password | valeur de `AIRBYTE_DB_PASSWORD` dans `.env` | |
| SSL / SSL Mode | désactivé / `disable` | base locale sans certificat ; à activer sur AWS (RDS) |
| SSH Tunnel Method | `No Tunnel` | |
| Options avancées | valeurs par défaut | en particulier **Disable Final Tables = off** |

Cliquer sur **Set up destination** : Airbyte teste la connexion et doit afficher un succès.

**Comment Airbyte écrit les données (mode « Direct Load », destination 3.x)** : chaque flux devient
une table de `raw`. Les champs de premier niveau de la source y deviennent des colonnes (texte →
`VARCHAR`, nombre → `DECIMAL`, objet ou tableau → `JSONB`), sans aucune règle métier. Airbyte ajoute
quatre colonnes techniques :

| Colonne | Rôle |
|---|---|
| `_airbyte_raw_id` | identifiant unique de l'enregistrement |
| `_airbyte_extracted_at` | date et heure d'extraction (sert à la traçabilité et au calcul du délai de mise à disposition) |
| `_airbyte_meta` | anomalies rencontrées pendant le chargement (valeur tronquée, type invalide…) |
| `_airbyte_generation_id` | numéro de « génération » de la synchro |

## 2. Source InfoClimat (JSON)

Menu **Sources** → **New source** → **File (CSV, JSON, Excel, Feather, Parquet)**.

Tant qu'aucune source n'existe, le bouton **New source** n'apparaît pas : le menu **Sources** ouvre
directement le catalogue des connecteurs. Taper `File` dans la barre de recherche. Le bouton
**Request a new connector** sert à demander à Airbyte un connecteur qui n'existe pas : ne pas l'utiliser.

| Champ | Valeur | Pourquoi |
|---|---|---|
| Source name | `InfoClimat - stations Hauts-de-France` | |
| Dataset Name | `infoclimat` | nom du flux, donc de la table : `raw.infoclimat` |
| File Format | `json` | |
| Storage Provider | `S3: Amazon Web Services` | le fichier est déposé dans le bucket du projet (voir [aws_configuration.md](aws_configuration.md)) |
| AWS Access Key ID / AWS Secret Access Key | clés de l'utilisateur IAM `airbyte-s3-reader` | lecture seule ; saisies directement dans Airbyte, jamais écrites dans le projet |
| URL | `s3://greencoop-forecast-sources-<id-compte>-eu-north-1-an/infoclimat/Data_Source1_011024-071024.json` | le connecteur trouve seul la région du bucket |
| Reader Options | vide | |

Cliquer sur **Set up source** (ou **Save changes** pour une source existante) : Airbyte lit le fichier
et en déduit le schéma.

Historique : la première synchro (08/12/2026) lisait le fichier public d'OpenClassrooms en
`HTTPS: Public Web` (`https://s3.eu-west-1.amazonaws.com/course.oc-static.com/projects/922_Data+Engineer/922_P8/Data_Source1_011024-071024.json`).
Depuis le 11/12/2026, la source lit la copie déposée dans le bucket du projet.

Le connecteur lit le fichier JSON **en entier, comme un seul enregistrement** : `raw.infoclimat`
contiendra donc une ligne, avec une colonne par clé de premier niveau du JSON. C'est voulu : la
donnée reste exactement telle que la source l'a produite, et c'est dbt qui la dépliera.

## 3. Connexion InfoClimat → PostgreSQL

Menu **Connections** → **New connection** → source `InfoClimat…` → destination `PostgreSQL…`.

| Paramètre | Valeur | Pourquoi |
|---|---|---|
| Stream `infoclimat` | activé | |
| Sync mode | `Full refresh` + `Overwrite` | le connecteur File ne sait faire que du full refresh ; *Overwrite* remplace la table à chaque synchro, donc pas de doublons |
| Destination Namespace | `Destination-defined` | utilise le schéma par défaut de la destination : `raw` |
| Stream Prefix | aucun | |
| Schedule type | `Manual` | la source est un export figé : on relance à la main quand le fichier change |
| Detect and propagate schema changes | valeur par défaut | |

Cliquer sur **Set up connection**, puis **Sync now**.

En déclenchement manuel, le statut **Pending** signifie que la connexion n'a encore jamais tourné : rien
ne part tant qu'on n'a pas cliqué sur **Sync now**.

## 4. Source Weather Underground (CSV sur S3)

Les Excel Weather Underground ne sont pas lus directement : le connecteur File enchaîne leurs feuilles
sans garder leur nom (seule trace de la date) et le connecteur S3 ne lit pas l'Excel. Le script
`scripts/split_wunderground_excel.py` écrit donc chaque feuille dans son propre CSV, sans modifier
les valeurs, puis les CSV sont déposés sur S3 à côté des Excel originaux (voir
[aws_configuration.md](aws_configuration.md)).

Menu **Sources** → **New source** → **S3** (connecteur S3 4.17.4).

| Champ | Valeur | Pourquoi |
|---|---|---|
| Source name | `Weather Underground - stations (S3)` | |
| Delivery Method | `Replicate Records` | lit le contenu des CSV et écrit une ligne par relevé (*Copy Raw Files* copierait les fichiers sans les ouvrir) |
| Bucket | `greencoop-forecast-sources-<id-compte>-eu-north-1-an` | |
| Authentication | `IAM User` : clés de `airbyte-s3-reader` | mêmes clés en lecture seule que pour InfoClimat |
| AWS Region | `eu-north-1` | |
| Stream → Name | `weather_underground` | table `raw.weather_underground` |
| Stream → Globs | `weather_underground/par_feuille/**/*.csv` | les 14 CSV des deux stations, et rien d'autre (pas les Excel) |
| Stream → Format | `CSV Format`, **Inference Type = `None`** | toutes les colonnes restent du texte, comme dans la source |
| Autres options | valeurs par défaut | |

Le connecteur ajoute deux colonnes à chaque ligne :

| Colonne | Contenu |
|---|---|
| `_ab_source_file_url` | chemin du CSV dans le bucket, ex. `weather_underground/par_feuille/Weather+Underground+-+Ichtegem,+BE/011024.csv` : station et feuille (date) |
| `_ab_source_file_last_modified` | date de dépôt du fichier sur S3 |

Les noms de colonnes sont adaptés par la destination : `Dew Point` → `Dew_Point`,
`Precip. Rate.` → `Precip__Rate_`, `Precip. Accum.` → `Precip__Accum_`. Ils gardent leurs majuscules :
en SQL, il faut les écrire entre guillemets (`"Temperature"`).

## 5. Connexion Weather Underground → PostgreSQL

Mêmes réglages que pour InfoClimat : flux `weather_underground` en `Full refresh | Overwrite`,
namespace `Destination-defined`, sans préfixe, déclenchement `Manual`.

## 6. Le même Airbyte sur AWS

Sur AWS, Airbyte tourne sur une machine EC2 et charge les mêmes fichiers dans RDS. Interface :
<http://localhost:8001>, à travers le tunnel (voir [deploiement_aws.md](deploiement_aws.md)). Les sources
et les connexions ont les mêmes réglages qu'en local. Seule la destination change :

| Champ | En local | Sur AWS |
|---|---|---|
| Destination name | `PostgreSQL GreenAndCoop - raw` | `RDS GreenAndCoop - raw` |
| Host | `host.docker.internal` | adresse de la base RDS, `greencoop-db.….eu-north-1.rds.amazonaws.com` |
| Password | `AIRBYTE_DB_PASSWORD` dans `.env` | secret du compte `airbyte_loader` dans Secrets Manager |
| SSL / SSL Mode | désactivé / `disable` | activé / `require` : RDS refuse les connexions non chiffrées |

Les mots de passe et les clés se collent avec `.\infra\aws\airbyte.ps1 coller-secrets`, qui les met dans
le presse-papiers sans les afficher, puis le vide.

Sur AWS, les colonnes de Weather Underground ont été vérifiées avant le premier chargement : toutes sont
de type `String`.

## 7. État des connexions

| Connexion | Mode | Fréquence | Dernière synchro | Résultat |
|---|---|---|---|---|
| InfoClimat → PostgreSQL local | `Full refresh \| Overwrite` | manuelle : la source est un export figé (cible en production : toutes les heures) | 11/12/2026 16:09 UTC, depuis le bucket S3 | `succeeded`, 1 enregistrement, 267 Ko, 1 min 44 s |
| Weather Underground → PostgreSQL local | `Full refresh \| Overwrite` | manuelle (même raison) | 11/12/2026 16:45 UTC | `succeeded`, 3 807 lignes issues de 14 CSV |
| InfoClimat → RDS | `Full refresh \| Overwrite` | manuelle | 23/12/2026 15:48 UTC | `succeeded`, 1 enregistrement |
| Weather Underground → RDS | `Full refresh \| Overwrite` | manuelle | 23/12/2026 15:50 UTC | `succeeded`, 3 807 lignes |

Erreurs rencontrées et contenu chargé : voir l'étape 1 du [journal de bord](journal_de_bord.md).

## Points d'attention

- **Vues dbt et mode Overwrite** : à chaque synchro, Airbyte supprime puis recrée ses tables. Une vue
  dbt qui lit une table de `raw` bloquerait ce `DROP TABLE`. Il faudra en tenir compte à l'étape dbt :
  matérialiser le staging en tables, ou activer *Drop tables with CASCADE* et relancer dbt après chaque
  synchro.
- **Excel Weather Underground** : si un Excel source change, relancer
  `scripts/split_wunderground_excel.py`, redéposer le dossier `par_feuille/` sur S3, puis synchroniser.
