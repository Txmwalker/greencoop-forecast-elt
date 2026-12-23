-- Table de faits : un relevé météo par ligne (une station à une date-heure donnée).
-- Clés vers les dimensions : station_key → dim_weather_stations, date_key → dim_date (jour local).
-- Mesures en unités métriques ; une mesure non fournie par la station est NULL.
--
-- La clé du relevé utilise l'instant en secondes depuis 1970 (epoch), et non observed_at
-- converti en texte : ce texte dépend du fuseau horaire de la session PostgreSQL, et la clé
-- changerait alors d'une exécution à l'autre pour les mêmes données.
--
-- Index (créés par dbt après la construction de la table) :
--   - clé primaire observation_key                → index unique, créé par le contrat (yml) ;
--   - unicité (station_key, observed_at)          → index unique, créé par le contrat (yml) :
--     sert la jointure avec dim_weather_stations et les filtres « une station sur une période » ;
--   - date_key (ci-dessous)                       → sert la jointure avec dim_date et les
--     filtres et agrégations par jour, toutes stations confondues.
-- Pas d'autre index : chaque index ralentit la construction et occupe de la place.
--
-- La ligne suivante place ce modèle après les contrôles bloquants de la couche intermediate : si
-- l'un d'eux échoue, la table n'est pas reconstruite et garde ses dernières données valides.
-- depends_on: {{ ref('int_station_daily_completeness') }}

{{
    config(
        indexes=[
            {'columns': ['date_key']},
        ]
    )
}}

select
    {{ dbt_utils.generate_surrogate_key(['source', 'station_id', 'extract(epoch from observed_at)::bigint']) }}
                                                                                     as observation_key,
    {{ dbt_utils.generate_surrogate_key(['source', 'station_id']) }}                 as station_key,
    to_char(observed_at_local, 'YYYYMMDD')::integer                                  as date_key,

    observed_at,
    observed_at_local,

    temperature_c,
    dew_point_c,
    humidity_pct,
    pressure_hpa,
    wind_speed_kmh,
    wind_gust_kmh,
    wind_direction_deg,
    precip_1h_mm,
    precip_3h_mm,
    precip_rate_mm_h,
    precip_accum_mm,
    uv_index,
    solar_radiation_wm2,
    visibility_m,
    cloud_cover_octas,
    present_weather_code,
    snow_depth_cm,

    -- Traçabilité : d'où vient la ligne et quand elle a été chargée
    source_file,
    source_record_id,
    loaded_at
from {{ ref('int_weather_observations_unioned') }}
