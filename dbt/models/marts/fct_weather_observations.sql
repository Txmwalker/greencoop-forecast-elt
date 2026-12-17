-- Table de faits : un relevé météo par ligne (une station à une date-heure donnée).
-- Clés vers les dimensions : station_key → dim_weather_stations, date_key → dim_date (jour local).
-- Mesures en unités métriques ; une mesure non fournie par la station est NULL.

select
    {{ dbt_utils.generate_surrogate_key(['source', 'station_id', 'observed_at']) }}  as observation_key,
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
