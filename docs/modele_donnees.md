# Modèle de données – Forecast 2.0

Comment les données circulent dans PostgreSQL (`greencoop_weather`), et comment interroger le schéma
en étoile final.

## 1. Les couches (un schéma PostgreSQL par couche)

| Schéma | Créé par | Contenu | Matérialisation |
|---|---|---|---|
| `raw` | Airbyte | données brutes, telles que dans les fichiers sources | tables |
| `seeds` | dbt (seed) | métadonnées des stations Weather Underground fournies par GreenAndCoop | table |
| `staging` | dbt | une table par source : champs renommés, valeurs converties en nombres, unités harmonisées | tables |
| `intermediate` | dbt | les deux sources réunies au même format | vues |
| `marts` | dbt | **schéma en étoile** pour les Data Scientists, et table de qualité par station et par jour | tables, avec contraintes et index |

```mermaid
flowchart LR
    subgraph raw
        R1[raw.infoclimat]
        R2[raw.weather_underground]
    end
    subgraph seeds
        S1[weather_underground_stations]
    end
    subgraph staging
        A[stg_infoclimat__stations].
        B[stg_infoclimat__observations]
        C[stg_weather_underground__stations]
        D[stg_weather_underground__observations]
    end
    subgraph intermediate
        E[int_weather_stations_unioned]
        F[int_weather_observations_unioned]
        K[int_station_daily_completeness]
    end
    subgraph marts
        G[dim_weather_stations]
        H[dim_date]
        I[fct_weather_observations]
        J[rpt_station_daily_quality]
    end
    R1 --> A & B
    R2 --> D
    S1 --> C
    A & C --> E
    B & D --> F
    C --> F
    E --> F
    E & F --> K
    E --> G
    F --> I
    K --> G & H & I & J
    G & H & I --> J
```

## 2. Schéma en étoile (`marts`)

```mermaid
erDiagram
    dim_weather_stations ||--o{ fct_weather_observations : station_key
    dim_date ||--o{ fct_weather_observations : date_key
    dim_weather_stations ||--o{ rpt_station_daily_quality : station_key
    dim_date ||--o{ rpt_station_daily_quality : date_key

    dim_weather_stations {
        text station_key PK
        text station_id
        text station_name
        text source
        text station_type
        boolean is_amateur
        text city
        text country
        numeric latitude
        numeric longitude
        numeric elevation_m
        text timezone
        integer expected_interval_minutes
        text hardware
        text software
    }
    dim_date {
        integer date_key PK
        date date_day
        integer year
        integer month
        text month_name
        integer day_of_week
        text day_name
        boolean is_weekend
    }
    fct_weather_observations {
        text observation_key PK
        text station_key FK
        integer date_key FK
        timestamptz observed_at
        timestamp observed_at_local
        numeric temperature_c
        numeric humidity_pct
        numeric pressure_hpa
        numeric wind_speed_kmh
        numeric precip_1h_mm
        numeric solar_radiation_wm2
        timestamptz loaded_at
    }
    rpt_station_daily_quality {
        text station_key PK
        integer date_key PK
        integer nb_expected
        bigint nb_observations
        numeric completeness_pct
        bigint nb_irregular_intervals
        bigint nb_missing_wind_direction
    }
```

### `fct_weather_observations` – les relevés (4 950 lignes)

**Grain : un relevé d'une station à une date-heure.** Toutes les stations fournissent température,
point de rosée, humidité, pression, vent (vitesse, rafales, direction). Les autres mesures dépendent
de la source :

| Mesure | Unité | InfoClimat | Weather Underground |
|---|---|---|---|
| `temperature_c`, `dew_point_c` | °C | oui | oui (converti de °F) |
| `humidity_pct` | % | oui | oui |
| `pressure_hpa` | hPa | oui | oui (converti de inHg) |
| `wind_speed_kmh`, `wind_gust_kmh` | km/h | oui | oui (converti de mph) |
| `wind_direction_deg` | degrés | oui | oui (déduit du point cardinal) |
| `precip_1h_mm`, `precip_3h_mm` | mm | oui | — |
| `precip_rate_mm_h` | mm/h | — | oui (converti de in/h) |
| `precip_accum_mm` | mm (cumul depuis minuit) | — | oui (converti de in) |
| `uv_index`, `solar_radiation_wm2` | —, W/m² | — | oui |
| `visibility_m`, `cloud_cover_octas`, `present_weather_code`, `snow_depth_cm` | m, octas, code OMM, cm | Lille-Lesquin seulement | — |

Les précipitations ne sont pas fusionnées : « pluie sur 1 h », « intensité » et « cumul depuis minuit »
sont des grandeurs différentes.

Direction du vent : **vide par vent calme** (vitesse nulle), car les capteurs renvoient alors une
direction sans signification (0 de convention, girouette figée). La valeur d'origine reste dans `raw`.

Horodatage : `observed_at` est en **UTC** (comparable entre stations), `observed_at_local` en heure
locale de la station. `date_key` correspond au jour **local**.

Clé : `observation_key` est un hachage de la source, de la station et de l'instant du relevé en
secondes depuis 1970 (`extract(epoch from observed_at)`). Elle ne dépend donc pas du fuseau horaire
de la session PostgreSQL.

Traçabilité : `source_file` (CSV d'origine sur S3), `source_record_id` (identifiant Airbyte),
`loaded_at` (date de chargement, utile pour mesurer le délai de mise à disposition).

### `dim_weather_stations` – les stations (6 lignes)

| Station | Source | Type | Identifiant |
|---|---|---|---|
| Armentières, Bergues, Hazebrouck | InfoClimat (réseau StatIC) | amateur | 00052, 000R5, STATIC0010 |
| Lille-Lesquin | InfoClimat (synop) | officielle | 07015 |
| La Madeleine | Weather Underground | amateur | ILAMAD25 |
| WeerstationBS (Ichtegem, BE) | Weather Underground | amateur | IICHTE19 |

Pour les stations Weather Underground, la dimension contient les métadonnées fournies par
GreenAndCoop : ville, coordonnées, altitude, matériel, logiciel.

### `dim_date` – le calendrier (7 lignes, du 01/10 au 07/10/2024)

Tous les jours de la période attendue des sources (variables dbt), même sans relevé.

Année, trimestre, mois et nom du mois, semaine ISO, jour du mois, jour de la semaine (1 = lundi) et
son nom, indicateur de week-end.

### `rpt_station_daily_quality` – la qualité par station et par jour (26 lignes)

Une ligne par station et par jour local de la période **attendue** de sa source (variables dbt),
même un jour sans aucun relevé. Les relevés attendus et reçus viennent de
`int_station_daily_completeness`, où les contrôles bloquent avant la construction des marts.

| Colonne | Contenu |
|---|---|
| `nb_expected` | relevés attendus : créneaux de la station (toutes les 5, 10 ou 60 min) dans la partie du jour couverte par la période attendue |
| `nb_observations` | relevés reçus |
| `completeness_pct` | taux de complétude |
| `nb_irregular_intervals`, `max_interval_minutes` | écarts entre deux relevés différents du rythme attendu, et le plus long |
| `nb_missing_*` | relevés sans température, humidité, pression, vitesse du vent, ou sans direction **alors que le vent souffle** |
| `nb_calm_observations` | relevés par vent calme (pas de direction attendue) |

Constats actuels : complétude globale de 99,8 % ; Ichtegem à 99,5 % (trous jusqu'à 27 min les 02 et
03/10) et Lille-Lesquin à 98,4 % (arrêt une heure plus tôt le 07/10) ; 58 directions du vent
manquantes alors que le vent souffle (1,66 %). Détail et analyse : [qualite_donnees.md](qualite_donnees.md).

## 3. Intégrité, contrôles et performances

### Contraintes physiques (PostgreSQL)

Déclarées dans les contrats dbt des marts (`contract: enforced: true`) : dbt crée les tables avec
ces contraintes, et PostgreSQL refuse toute ligne qui les viole, même si les tests dbt ne sont pas
lancés.

| Table | Clé primaire | Unicité | Clés étrangères | NOT NULL | CHECK |
|---|---|---|---|---|---|
| `dim_weather_stations` | `station_key` | (`source`, `station_id`) | — | clés, nom, source, type, fuseau, intervalle | source et type autorisés, latitude, longitude, intervalle > 0 |
| `dim_date` | `date_key` | `date_day` | — | `date_day` | trimestre, mois, jour du mois, jour de la semaine |
| `fct_weather_observations` | `observation_key` | (`station_key`, `observed_at`) | `station_key` → stations, `date_key` → dates | clés, instants, traçabilité | 16 mesures : limites physiques (humidité 0-100 %, température -90 à 60 °C, pression 850-1 100 hPa, valeurs ≥ 0…) |
| `rpt_station_daily_quality` | (`station_key`, `date_key`) | — | → stations, → dates | clés | compteurs ≥ 0 |

### Tests de cohérence (dbt)

| Contrôle | Où | Exemple |
|---|---|---|
| **Non-vacuité** | sources et staging | une source vide fait échouer la construction |
| Unicité et non-nullité des clés | chaque couche | un relevé par station et par instant |
| Valeurs autorisées | stations | type `amateur` / `officielle` |
| **Plages de valeurs métier** | `int_weather_observations_unioned` (les 2 sources) | humidité 0-100 %, température -40 à 50 °C, pression 900-1 100 hPa, vent 0-200 km/h… |
| **Cohérence entre mesures** | idem | point de rosée ≤ température (+ 0,5 °C), rafales ≥ vent moyen, pas de direction par vent calme |
| **Aucune perte à la conversion** | test `assert_wu_conversion_sans_perte` | une valeur présente dans `raw` ne doit pas devenir NULL |
| **Complétude temporelle** | `int_station_daily_completeness` | aucun jour attendu sans relevé (erreur) ; au moins 90 % des relevés attendus par jour (avertissement) |
| **Période et stations attendues** | staging et intermediate | aucun relevé hors période ; les 4 stations InfoClimat présentes |
| **Saut entre relevés** | `int_weather_observations_unioned` (test générique maison) | température > 6 °C, humidité > 35 %, pression > 3 hPa en moins d'une heure (avertissement) |
| **Cohérence spatiale** | test `assert_coherence_spatiale_temperature` | stations à moins de 50 km : écart moyen de température ≤ 2 °C |
| Nom et coordonnées des stations | `int_weather_stations_unioned` | nom obligatoire, latitude et longitude possibles |
| Date de chargement | sources | obligatoire, comme dans la table de faits |
| Valeurs critiques | `int_weather_observations_unioned` | température, humidité, pression, vent obligatoires ; direction manquante : avertissement, bloquant au-delà de 2 % des relevés avec du vent |
| Relations | chaque couche | relevé → station connue ; faits et qualité → dimensions |

Tous les contrôles bloquants métier passent **avant** la construction des marts : s'ils échouent, les
tables finales gardent leurs dernières données valides. Chaque contrainte ci-dessus qui dépend des
données reçues a donc son test en amont.

Catalogue complet des 107 tests, résultats et anomalies corrigées : [qualite_donnees.md](qualite_donnees.md).

Les **contraintes** rejettent l'impossible ; les **tests** rejettent l'invraisemblable pour la région
et vérifient ce qu'une contrainte ne sait pas exprimer (comparaisons entre tables, complétude).

### Index

Configurés dans dbt, sur la table de faits (les dimensions, minuscules, n'ont que leurs clés) :

| Index | Origine | Sert à |
|---|---|---|
| `observation_key` (unique) | clé primaire | retrouver un relevé |
| (`station_key`, `observed_at`) (unique) | contrainte d'unicité | jointure avec les stations, « une station sur une période » |
| `date_key` | `config(indexes=…)` dans `fct_weather_observations.sql` | jointure avec le calendrier, filtres et agrégations par jour |

Mesures `EXPLAIN ANALYZE` sur une copie d'un million de lignes (4 ans de relevés simulés) :

| Requête | Sans index | Avec index |
|---|---|---|
| Une station sur une semaine, moyenne horaire | 88 ms | 3,5 ms |
| Un jour, toutes les stations | 82 ms | 1,5 ms |
| Un mois, moyenne par jour | 90 ms | 18 ms |

Les trois index pèsent 132 Mo pour 137 Mo de table, surtout à cause des clés hachées en texte (58 et
67 Mo contre 7 Mo pour `date_key`, un entier) : pas d'index supplémentaire sans besoin mesuré.

## 4. Interroger le schéma

Connexion en lecture seule avec le rôle `ds_reader` (Data Scientists, SageMaker plus tard).

**Température moyenne horaire par station, un jour donné :**

```sql
select
    s.station_name,
    date_trunc('hour', f.observed_at_local) as heure_locale,
    round(avg(f.temperature_c), 1)          as temperature_c
from marts.fct_weather_observations as f
join marts.dim_weather_stations as s using (station_key)
where f.date_key = 20241005
group by 1, 2
order by 1, 2;
```

**Synthèse quotidienne des stations amateurs :**

```sql
select
    d.date_day,
    d.day_name,
    s.station_name,
    min(f.temperature_c)   as temp_min_c,
    max(f.temperature_c)   as temp_max_c,
    max(f.wind_gust_kmh)   as rafale_max_kmh,
    count(*)               as nb_releves
from marts.fct_weather_observations as f
join marts.dim_weather_stations as s using (station_key)
join marts.dim_date as d using (date_key)
where s.is_amateur
group by 1, 2, 3
order by 1, 3;
```

**Taux de complétude et valeurs manquantes par station :**

```sql
select
    station_name,
    sum(nb_observations)                                        as releves,
    sum(nb_expected)                                            as attendus,
    round(100.0 * sum(nb_observations) / sum(nb_expected), 1)   as completude_pct,
    sum(nb_missing_wind_direction)                              as sans_direction_vent
from marts.rpt_station_daily_quality
group by 1
order by 4;
```

**Depuis Python (pandas) :**

```python
import os
import pandas as pd
from sqlalchemy import create_engine

engine = create_engine(
    f"postgresql+psycopg2://{os.environ['READER_DB_USER']}:{os.environ['READER_DB_PASSWORD']}"
    f"@{os.environ['POSTGRES_HOST']}:{os.environ['POSTGRES_PORT']}/{os.environ['POSTGRES_DB']}"
)
releves = pd.read_sql(
    """
    select f.*, s.station_name, s.is_amateur
    from marts.fct_weather_observations f
    join marts.dim_weather_stations s using (station_key)
    """,
    engine,
)
```

## 5. Reconstruire

```powershell
.\scripts\dbt.ps1 build
```

Ordre à respecter : synchroniser Airbyte, **puis** lancer dbt. Le staging est matérialisé en tables :
Airbyte peut donc remplacer les tables de `raw` sans être bloqué par des vues dbt.
