# Fiches notions – Forecast 2.0

Explications des outils et concepts du projet, à réutiliser pour la présentation.

## Airbyte

### À quoi ça sert

Airbyte fait la partie **E** et **L** de l'ELT : il **extrait** les données de leurs sources et les
**charge** dans la base, sans écrire de code pour chaque source. Le **T** (transformation) est fait
ensuite par dbt.

### Le problème qu'il résout

Les données du projet arrivent de sources et de formats différents :

- un fichier **JSON** sur S3 (InfoClimat) ;
- deux fichiers **Excel** (Weather Underground) ;
- demain peut-être une API, un CSV sur un FTP, une autre base…

Sans Airbyte, il faudrait écrire et maintenir un script par source : lire le fichier, gérer les
erreurs, créer les tables, éviter les doublons, relancer en cas de panne…

### Comment il fonctionne

Airbyte repose sur des **connecteurs** prêts à l'emploi (plus de 300) :

1. **Source** : par exemple le connecteur « File », qui lit un JSON ou un Excel depuis une URL.
2. **Destination** : le connecteur « Postgres », qui écrit dans la base `greencoop_weather`.
3. **Connexion** : relie une source à une destination et définit quoi copier, à quelle fréquence
   (toutes les heures, chaque jour…) et comment (tout recharger, ou seulement les nouvelles lignes).

Une fois la connexion configurée, Airbyte crée les tables dans le schéma `raw`, lance les
synchronisations automatiquement, garde un historique et signale les échecs.

### Place dans le pipeline

```
 Sources                 Airbyte                 PostgreSQL              dbt
┌──────────────┐                              ┌────────────────┐
│ JSON         │                              │ schéma raw     │    nettoie, convertit
│ InfoClimat   │──┐                           │ (données brutes│    les unités, unifie
└──────────────┘  │   Extract + Load          │ telles quelles)│──► les formats, teste
┌──────────────┐  ├──────────────────────────►│                │    la qualité
│ Excel        │──┤                           └────────────────┘         │
│ WUnderground │  │                                                      ▼
└──────────────┘──┘                           ┌────────────────┐
                                              │ tables propres │──► Data Scientists
                                              │ (marts)        │    (SageMaker)
                                              └────────────────┘
```

### Pourquoi charger brut puis transformer (ELT plutôt qu'ETL)

- **On ne perd rien** : la donnée brute reste intacte dans `raw`. Ça répond à la demande de
  conserver toutes les informations des sources.
- **On peut rejouer** : si une transformation est fausse, on la corrige dans dbt et on la relance,
  sans retélécharger les sources.
- **Chaque outil a un seul rôle** : Airbyte déplace, dbt transforme. C'est plus simple à maintenir
  et à expliquer.

### Dans ce projet

- Installé en local avec `abctl` (Airbyte 2.6.0), interface sur <http://localhost:8000>.
- Se connecte à PostgreSQL via `host.docker.internal:5432` avec le rôle `airbyte_loader`, qui
  n'a le droit d'écrire que dans ses propres schémas (`raw`, `airbyte_internal`).

**En résumé** : Airbyte est le « tapis roulant » qui amène les données brutes dans la base, de
façon automatique et répétable.

## Modes de synchronisation Airbyte

Chaque flux d'une connexion a un **mode de synchronisation**, qui répond à deux questions.

**1. Qu'est-ce qu'on lit dans la source ?**

| Mode | Ce qu'il fait | Exemple |
|---|---|---|
| **Full refresh** | relit toute la source à chaque fois | un fichier qu'on retélécharge en entier |
| **Incremental** | ne lit que ce qui est nouveau depuis la dernière fois (repère : une date, un identifiant) | une API qu'on interroge « depuis hier 18 h » |

**2. Qu'est-ce qu'on fait dans la table de destination ?**

| Mode | Ce qu'il fait | Risque |
|---|---|---|
| **Overwrite** | vide la table et la remplace | on perd l'historique des chargements précédents |
| **Append** | ajoute à la suite | doublons si on relit les mêmes données |
| **Append + Deduped** | ajoute puis garde une seule ligne par clé (ex. station + date) | demande une clé primaire |

**Dans ce projet** : le connecteur File ne sait faire que du **Full refresh**. On l'associe à
**Overwrite** : la table `raw.infoclimat` est remplacée à chaque synchro, donc sans doublon.

### Colonnes ajoutées par Airbyte

Chaque table chargée reçoit 4 colonnes techniques :

- `_airbyte_raw_id` : identifiant unique de la ligne ;
- `_airbyte_extracted_at` : date et heure de l'extraction, utile pour mesurer le **délai de mise à
  disposition** ;
- `_airbyte_meta` : ce qu'Airbyte a dû modifier pendant le chargement (valeur trop longue, type
  invalide…). `{"changes": []}` veut dire « rien » ;
- `_airbyte_generation_id` : numéro de la synchro qui a écrit la ligne.

### Fréquence (« Schedule »)

| Type | Usage |
|---|---|
| **Manual** | on lance soi-même avec *Sync now*. Pratique pour tester |
| **Scheduled** | toutes les heures, toutes les 24 h… |
| **Cron** | horaire précis (ex. chaque jour à 6 h) |

La bonne fréquence dépend du rythme auquel la source produit des données et du délai acceptable pour
ceux qui les utilisent. Synchroniser plus souvent que la source ne change ne sert à rien.

**En résumé** : *Full refresh / Incremental* dit **quoi lire**, *Overwrite / Append* dit **comment
écrire**, le *Schedule* dit **quand**.

## Amazon S3

### À quoi ça sert

S3 (*Simple Storage Service*) est le **stockage de fichiers** d'AWS. On y range des fichiers de
n'importe quel type (JSON, Excel, CSV, images…) dans des **buckets** (« compartiments » en français),
un peu comme des disques en ligne.

### Vocabulaire

| Terme | Sens |
|---|---|
| **Bucket** | le conteneur principal, avec un nom unique |
| **Objet** | un fichier stocké dans le bucket |
| **Clé** | le chemin complet de l'objet, ex. `infoclimat/Data_Source1_011024-071024.json`. Les « dossiers » ne sont qu'un préfixe dans la clé |
| **Versionnage** | garde les anciennes versions d'un fichier quand on le remplace |
| **URL S3** | `s3://nom-du-bucket/cle-du-fichier`, la forme utilisée par Airbyte |

### Place dans le pipeline

S3 est la **zone de dépôt** (*landing zone*) : les fichiers sources y arrivent tels quels, avant
qu'Airbyte ne les charge dans PostgreSQL.

```
 Fichiers sources ──► S3 (tels quels) ──► Airbyte ──► PostgreSQL (raw) ──► dbt
```

### Pourquoi c'est utile

- **On garde l'original** : en cas de doute sur une donnée, on peut toujours revenir au fichier
  d'origine.
- **Durable et sûr** : chiffré, non public, versionné.
- **Point d'entrée unique** : chaque nouvelle source est déposée au même endroit, et Airbyte la lit
  de la même façon.

## dbt

### À quoi ça sert

dbt (*data build tool*) fait le **T** de l'ELT : il **transforme** les données déjà chargées dans la
base, uniquement avec des requêtes SQL `select`. dbt se charge de créer les tables et les vues, dans
le bon ordre, et de tester le résultat.

### Vocabulaire

| Terme | Sens | Dans le projet |
|---|---|---|
| **Projet** | dossier contenant `dbt_project.yml` et les modèles | `dbt/` |
| **Profil** | les paramètres de connexion à la base | `dbt/profiles.yml`, rôle `dbt_transformer` |
| **Source** | une table chargée par un autre outil, déclarée dans un fichier YAML | `raw.infoclimat`, `raw.weather_underground` |
| **Modèle** | un fichier `.sql` contenant un `select` ; dbt en fait une table ou une vue | `stg_…`, `int_…`, `dim_…`, `fct_…` |
| **`source()` / `ref()`** | désignent une source ou un autre modèle ; dbt en déduit l'ordre d'exécution | `{{ ref('stg_infoclimat__stations') }}` |
| **Seed** | un petit CSV chargé tel quel dans la base | métadonnées des stations Weather Underground |
| **Macro** | une fonction réutilisable (Jinja) | conversions d'unités |
| **Test** | une règle vérifiée sur les données (unique, non nul, valeurs autorisées…) | 44 tests |
| **Matérialisation** | la forme créée dans la base : `table`, `view`… | staging en tables, intermediate en vues, marts en tables |

### Les couches

```
 raw ──► staging ──► intermediate ──► marts
 brut    nettoyé,     sources          tables finales
         une source   réunies          (schéma en étoile)
         à la fois
```

- **staging** : une table par source ; on renomme, on convertit les types et les unités. Pas de
  jointure entre sources.
- **intermediate** : on réunit les sources au même format.
- **marts** : les tables destinées aux utilisateurs, organisées en faits et dimensions.

Séparer les couches permet de savoir où chercher une erreur, et de réutiliser le travail : un
nouveau rapport repart des marts sans refaire le nettoyage.

### Commandes utiles

| Commande | Effet |
|---|---|
| `.\scripts\dbt.ps1 debug` | teste la connexion |
| `.\scripts\dbt.ps1 deps` | installe les paquets (`dbt_utils`) |
| `.\scripts\dbt.ps1 build` | charge les seeds, construit tous les modèles et lance tous les tests |
| `.\scripts\dbt.ps1 build --select +marts` | construit les marts et tout ce dont ils dépendent |

## Schéma en étoile

### Le principe

Une **table de faits** au centre, entourée de **tables de dimensions** :

```
           dim_date
               │
               │ date_key
               ▼
  fct_weather_observations ◄── station_key ── dim_weather_stations
```

- **Faits** : ce qu'on mesure, avec beaucoup de lignes. Ici, un relevé météo par ligne :
  température, vent, pluie…
- **Dimensions** : le contexte qui sert à filtrer et à regrouper, avec peu de lignes. Ici, *quelle
  station* (nom, type, position, matériel) et *quel jour* (jour de la semaine, week-end…).
- Chaque fait pointe vers ses dimensions par une **clé** (`station_key`, `date_key`).

### Pourquoi c'est pratique

- **Requêtes simples** : une jointure par dimension, toujours la même logique.
- **Lisible** pour les Data Scientists : les mesures d'un côté, le contexte de l'autre.
- **Évolutif** : ajouter une station, c'est une ligne de plus dans `dim_weather_stations` ; ajouter
  une dimension (par exemple la demande d'énergie), c'est une nouvelle table reliée aux faits.

## Contraintes, index et tests

### Trois outils, trois rôles

| Outil | Question à laquelle il répond | Qui l'applique | Dans le projet |
|---|---|---|---|
| **Test dbt** | « Les données sont-elles cohérentes ? » | dbt, quand on lance `dbt build` ou `dbt test` | plages de valeurs, rosée ≤ température, complétude, aucune perte |
| **Contrainte** | « Cette ligne a-t-elle le droit d'entrer dans la table ? » | PostgreSQL, à chaque écriture, toujours | clés primaires, unicité, clés étrangères, NOT NULL, CHECK |
| **Index** | « Comment retrouver vite les lignes ? » | PostgreSQL, à chaque requête | `date_key`, (`station_key`, `observed_at`) |

### Les contraintes

- **Clé primaire** : identifie chaque ligne, unique et jamais vide (`observation_key`).
- **Unicité** : interdit deux lignes avec la même valeur, ex. deux relevés d'une station au même
  instant.
- **Clé étrangère** : une valeur doit exister dans une autre table ; un relevé ne peut pas pointer
  vers une station qui n'existe pas.
- **NOT NULL** : la valeur est obligatoire.
- **CHECK** : une règle sur la valeur, ex. `humidity_pct between 0 and 100`.

Pourquoi en plus des tests ? Un test ne protège que si on le lance. Avec `dbt run` (sans les tests),
une humidité à 150 % entrait dans la table finale ; avec la contrainte CHECK, PostgreSQL la refuse.

### Les tests de cohérence

- **Plages de valeurs** : une température de 80 °C ou une humidité de 150 % est une erreur.
- **Cohérence entre colonnes** : le point de rosée ne peut pas dépasser la température.
- **Complétude temporelle** : chaque station doit avoir des relevés chaque jour, au rythme attendu.
  On compare les relevés reçus aux relevés attendus, et un jour sans aucun relevé fait échouer le
  build.

### Les index

Un index est comme l'**index d'un livre** : au lieu de lire toutes les pages (toutes les lignes), on
va directement à la bonne. Sur un million de relevés, chercher une journée passe de 82 ms à 1,5 ms.

Mais un index a un coût : il prend de la place (ici presque autant que la table) et ralentit les
écritures. On n'en crée donc que sur les colonnes vraiment utilisées dans les **jointures** (clés
étrangères) et les **filtres** fréquents (date, station).

`EXPLAIN ANALYZE` devant une requête montre si PostgreSQL utilise un index (`Index Scan`) ou lit
toute la table (`Seq Scan`), et combien de temps il met.

**Piège** : `select count(*) from (select ..., avg(...) ...)` ne mesure pas le calcul des moyennes.
PostgreSQL voit que personne ne les lit et ne les calcule pas. Il faut mettre `EXPLAIN ANALYZE`
directement devant la requête qui affiche les moyennes.

## Tests dbt, documentation et lineage

### Les deux familles de tests

| Famille | Ce que c'est | Exemples du projet |
|---|---|---|
| **Tests standards** (fournis par dbt) | quatre tests prêts à l'emploi, déclarés en une ligne dans un fichier YAML | `unique`, `not_null`, `relationships` (la clé existe dans l'autre table), `accepted_values` |
| **Tests métier** (écrits pour le projet) | des règles propres au domaine : un test échoue si sa requête SQL renvoie au moins une ligne | humidité ≤ 100 %, point de rosée ≤ température, pas de saut brutal, stations voisines cohérentes |

Un test métier peut être **singulier** (un fichier SQL pour un cas précis, dans `tests/`) ou
**générique** (une règle paramétrable réutilisable sur plusieurs colonnes, dans `tests/generic/`,
comme `variation_max_entre_releves`).

### Gravité

- `error` : le build s'arrête, et ce qui dépend du test n'est pas construit.
- `warn` : avertissement, le build continue ; à examiner.
- `warn_if` / `error_if` : seuils en **nombre de lignes**. Pour une proportion (2 % des relevés),
  mieux vaut un test SQL qui calcule le ratio : il reste juste quand le volume change.
- `store_failures` : les lignes en défaut sont gardées dans une table pour l'analyse.

Un test en échec ne s'ignore pas : on corrige la donnée ou la règle.

### Trois pièges à connaître

1. **La table vide.** Un test cherche des lignes fausses. Sans aucune ligne, il n'en trouve pas, et
   il passe. Il faut un test qui vérifie qu'il y a des données (`table_non_vide`).
2. **L'attendu déduit du reçu.** Si on calcule la période à partir des données reçues, une première
   journée absente ne manque à personne. C'est comme faire l'appel avec la liste des présents :
   il n'y a jamais d'absent. L'attendu se définit à part, dans des **variables dbt** (`vars`).
3. **Le contrôle trop tardif.** Un test placé après la table finale voit l'erreur une fois la table
   déjà remplacée. Placé avant, il laisse en place les dernières données valides.

### La documentation

dbt génère un **site web** à partir des descriptions écrites dans les fichiers YAML : chaque table,
chaque colonne, chaque test, le code SQL de chaque modèle.

- `dbt docs generate` construit le site ; `dbt docs serve` l'affiche dans le navigateur.
- Les blocs `{% docs nom %}…{% enddocs %}` permettent d'écrire une définition une seule fois et de
  la réutiliser partout.
- `persist_docs` copie les descriptions dans la base (commentaires PostgreSQL).

### Le lineage

Le **lineage** (lignage) est le graphe qui montre d'où vient chaque table : les sources à gauche,
puis chaque transformation, jusqu'aux tables finales à droite. dbt le déduit tout seul des `ref()`
et `source()` du code.

Il sert à :

- **vérifier la cohérence** : chaque couche ne doit lire que la précédente ;
- **mesurer l'impact** d'un changement : si une source change, on voit tout ce qui en dépend ;
- **expliquer** le pipeline (démo, soutenance).

## IAM (gestion des droits AWS)

### À quoi ça sert

IAM (*Identity and Access Management*) décide **qui a le droit de faire quoi** sur le compte AWS.

### Vocabulaire

| Terme | Sens |
|---|---|
| **Utilisateur IAM** | une identité, pour une personne ou un outil. Ici `airbyte-s3-reader`, pour Airbyte |
| **Politique** | un document JSON qui liste les actions autorisées (`s3:GetObject`…) et sur quoi (`arn:aws:s3:::bucket/*`) |
| **ARN** | l'identifiant unique d'une ressource AWS, ex. `arn:aws:s3:::nom-du-bucket` |
| **Clé d'accès** | un couple identifiant + secret qui permet à un programme d'agir avec les droits de l'utilisateur |

### Le principe du moindre privilège

On donne à chaque outil **uniquement** les droits dont il a besoin. Airbyte doit lire des fichiers :
il a le droit de lister et de lire **un seul bucket**, rien d'autre. Si sa clé était volée, le
voleur ne pourrait ni modifier, ni supprimer, ni créer de ressource payante.

C'est le même principe que pour les rôles PostgreSQL du projet (`airbyte_loader`,
`dbt_transformer`, `ds_reader`).

### Règles de sécurité

- Une clé d'accès secrète ne s'affiche **qu'une fois** : on la range dans un gestionnaire de mots de
  passe.
- Jamais de clé dans le code, dans un fichier synchronisé ou dans un message.
