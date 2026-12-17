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
| `marts` | dbt | **schéma en étoile** pour les Data Scientists | tables |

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
        A[stg_infoclimat__stations]
        B[stg_infoclimat__observations]
        C[stg_weather_underground__stations]
        D[stg_weather_underground__observations]
    end
    subgraph intermediate
        E[int_weather_stations_unioned]
        F[int_weather_observations_unioned]
    end
    subgraph marts
        G[dim_weather_stations]
        H[dim_date]
        I[fct_weather_observations]
    end
    R1 --> A & B
    R2 --> D
    S1 --> C
    A & C --> E
    B & D --> F
    C --> F
    E --> F
    E --> G
    F --> H & I
```

## 2. Schéma en étoile (`marts`)

```mermaid
erDiagram
    dim_weather_stations ||--o{ fct_weather_observations : station_key
    dim_date ||--o{ fct_weather_observations : date_key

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

Horodatage : `observed_at` est en **UTC** (comparable entre stations), `observed_at_local` en heure
locale de la station. `date_key` correspond au jour **local**.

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

Année, trimestre, mois et nom du mois, semaine ISO, jour du mois, jour de la semaine (1 = lundi) et
son nom, indicateur de week-end.

## 3. Interroger le schéma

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

## 4. Reconstruire

```powershell
.\scripts\dbt.ps1 build
```

Ordre à respecter : synchroniser Airbyte, **puis** lancer dbt. Le staging est matérialisé en tables :
Airbyte peut donc remplacer les tables de `raw` sans être bloqué par des vues dbt.
