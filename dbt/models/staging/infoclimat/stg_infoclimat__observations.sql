-- Une ligne par relevé InfoClimat (station × date-heure UTC).
-- Le JSON `hourly` est déplié ; les valeurs, stockées en texte, deviennent des nombres.
-- Les unités d'InfoClimat sont déjà métriques (°C, hPa, km/h, mm) : aucune conversion.

with source as (

    select
        hourly,
        _airbyte_raw_id,
        _airbyte_extracted_at
    from {{ source('infoclimat', 'infoclimat') }}

),

readings as (

    select
        reading.value                   as reading,
        source._airbyte_raw_id          as source_record_id,
        source._airbyte_extracted_at    as loaded_at
    from source
    cross join lateral jsonb_each(source.hourly) as station(station_id, readings)
    cross join lateral jsonb_array_elements(station.readings) as reading(value)
    where station.station_id <> '_params'

)

select
    reading ->> 'id_station'                                    as station_id,
    (reading ->> 'dh_utc')::timestamp at time zone 'UTC'        as observed_at,

    {{ to_numeric("reading ->> 'temperature'") }}               as temperature_c,
    {{ to_numeric("reading ->> 'point_de_rosee'") }}            as dew_point_c,
    {{ to_numeric("reading ->> 'humidite'") }}                  as humidity_pct,
    {{ to_numeric("reading ->> 'pression'") }}                  as pressure_hpa,
    {{ to_numeric("reading ->> 'vent_moyen'") }}                as wind_speed_kmh,
    {{ to_numeric("reading ->> 'vent_rafales'") }}              as wind_gust_kmh,
    {{ to_numeric("reading ->> 'vent_direction'") }}            as wind_direction_deg,
    {{ to_numeric("reading ->> 'pluie_1h'") }}                  as precip_1h_mm,
    {{ to_numeric("reading ->> 'pluie_3h'") }}                  as precip_3h_mm,

    -- Variables de la station synoptique (Lille-Lesquin) uniquement
    {{ to_numeric("reading ->> 'visibilite'") }}                as visibility_m,
    {{ to_numeric("reading ->> 'nebulosite'") }}                as cloud_cover_octas,
    nullif(trim(reading ->> 'temps_omm'), '')                   as present_weather_code,
    {{ to_numeric("reading ->> 'neige_au_sol'") }}              as snow_depth_cm,

    source_record_id,
    loaded_at
from readings
