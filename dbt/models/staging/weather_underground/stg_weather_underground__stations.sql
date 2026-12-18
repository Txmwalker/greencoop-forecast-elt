-- Métadonnées des stations amateurs Weather Underground, fournies par GreenAndCoop (seed).

select
    station_id,
    station_name,
    city,
    state,
    country,
    latitude,
    longitude,
    elevation_m,
    hardware,
    software,
    timezone,
    expected_interval_minutes,
    source_file_name
from {{ ref('weather_underground_stations') }}
