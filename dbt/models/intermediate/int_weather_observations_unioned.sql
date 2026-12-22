-- Tous les relevés, InfoClimat et Weather Underground, au même format :
--   - mêmes noms de colonnes et mêmes unités (°C, hPa, km/h, mm) ;
--   - date-heure en UTC (observed_at) et en heure locale de la station (observed_at_local) ;
--   - une mesure qu'une source ne fournit pas reste NULL.
-- Weather Underground : la station est retrouvée grâce au nom du fichier Excel (seed des
-- stations), et l'heure locale est convertie en UTC avec le fuseau de la station.

with stations as (

    select source, station_id, timezone
    from {{ ref('int_weather_stations_unioned') }}

),

infoclimat as (

    select
        'infoclimat'                    as source,
        station_id,
        observed_at,
        temperature_c,
        dew_point_c,
        humidity_pct,
        pressure_hpa,
        wind_speed_kmh,
        wind_gust_kmh,
        wind_direction_deg,
        precip_1h_mm,
        precip_3h_mm,
        cast(null as numeric)           as precip_rate_mm_h,
        cast(null as numeric)           as precip_accum_mm,
        cast(null as numeric)           as uv_index,
        cast(null as numeric)           as solar_radiation_wm2,
        visibility_m,
        cloud_cover_octas,
        present_weather_code,
        snow_depth_cm,
        cast(null as text)              as source_file,
        source_record_id,
        loaded_at
    from {{ ref('stg_infoclimat__observations') }}

),

weather_underground as (

    select
        'weather_underground'                                   as source,
        wu_stations.station_id,
        observations.observed_at_local at time zone wu_stations.timezone as observed_at,
        observations.temperature_c,
        observations.dew_point_c,
        observations.humidity_pct,
        observations.pressure_hpa,
        observations.wind_speed_kmh,
        observations.wind_gust_kmh,
        observations.wind_direction_deg,
        cast(null as numeric)                                   as precip_1h_mm,
        cast(null as numeric)                                   as precip_3h_mm,
        observations.precip_rate_mm_h,
        observations.precip_accum_mm,
        observations.uv_index,
        observations.solar_radiation_wm2,
        cast(null as numeric)                                   as visibility_m,
        cast(null as numeric)                                   as cloud_cover_octas,
        cast(null as text)                                      as present_weather_code,
        cast(null as numeric)                                   as snow_depth_cm,
        observations.source_file,
        observations.source_record_id,
        observations.loaded_at
    from {{ ref('stg_weather_underground__observations') }} as observations
    left join {{ ref('stg_weather_underground__stations') }} as wu_stations
        on observations.source_file_name = wu_stations.source_file_name

),

unioned as (

    select * from infoclimat
    union all
    select * from weather_underground

)

select
    unioned.source,
    unioned.station_id,
    unioned.observed_at,
    unioned.observed_at at time zone stations.timezone     as observed_at_local,
    unioned.temperature_c,
    unioned.dew_point_c,
    unioned.humidity_pct,
    unioned.pressure_hpa,
    unioned.wind_speed_kmh,
    unioned.wind_gust_kmh,
    -- Par vent calme, la direction n'existe pas. Les capteurs en renvoient pourtant une : 0 à
    -- Hazebrouck (convention « calme » des messages synop, qui se lirait ici « vent du nord »),
    -- girouette figée sur sa dernière position à La Madeleine. On la vide (1 431 relevés au
    -- 18/12/2026) ; la valeur d'origine reste dans raw.
    case
        when unioned.wind_speed_kmh = 0 then null
        else unioned.wind_direction_deg
    end                                                     as wind_direction_deg,
    unioned.precip_1h_mm,
    unioned.precip_3h_mm,
    unioned.precip_rate_mm_h,
    unioned.precip_accum_mm,
    unioned.uv_index,
    unioned.solar_radiation_wm2,
    unioned.visibility_m,
    unioned.cloud_cover_octas,
    unioned.present_weather_code,
    unioned.snow_depth_cm,
    unioned.source_file,
    unioned.source_record_id,
    unioned.loaded_at
from unioned
left join stations
    on unioned.source = stations.source
    and unioned.station_id = stations.station_id
