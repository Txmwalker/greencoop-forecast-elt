-- Dimension des stations météo : une ligne par station, toutes sources confondues.
-- Contient les métadonnées des stations amateurs (matériel, logiciel, coordonnées, altitude…).
--
-- La ligne suivante place ce modèle après les contrôles bloquants de la couche intermediate. Sans
-- elle, la dimension serait reconstruite même quand la table de faits est conservée, et
-- PostgreSQL supprimerait les clés étrangères qui les relient.
-- depends_on: {{ ref('int_station_daily_completeness') }}

select
    {{ dbt_utils.generate_surrogate_key(['source', 'station_id']) }}   as station_key,
    station_id,
    station_name,
    source,
    station_type,
    station_type = 'amateur'                                           as is_amateur,
    source_station_type,
    city,
    state,
    country,
    latitude,
    longitude,
    elevation_m,
    timezone,
    expected_interval_minutes,
    hardware,
    software,
    data_provider,
    license,
    license_url,
    metadata_url
from {{ ref('int_weather_stations_unioned') }}
