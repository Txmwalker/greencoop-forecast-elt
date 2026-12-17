-- Une ligne par relevé Weather Underground (fichier × heure locale).
-- 1. La station et le jour sont lus dans le chemin du CSV (…/<fichier Excel>/<DDMMYY>.csv).
-- 2. Chaque mesure « valeur + espace insécable + unité » est séparée en nombre et unité.
-- 3. Les valeurs sont converties dans les unités d'InfoClimat (°C, hPa, km/h, mm), selon l'unité
--    lue : une unité inattendue donne NULL plutôt qu'une conversion fausse.
-- La conversion de l'heure locale en UTC se fait dans la couche intermediate, avec le fuseau de la
-- station.

with source as (

    select * from {{ source('weather_underground', 'weather_underground') }}

),

parsed as (

    select
        substring(_ab_source_file_url from '([^/]+)/[^/]+\.csv$')   as source_file_name,
        substring(_ab_source_file_url from '([^/]+)\.csv$')         as sheet_name,
        "Time"                                                      as time_text,

        {{ wu_value('"Temperature"') }}        as temperature_value,
        {{ wu_unit('"Temperature"') }}         as temperature_unit,
        {{ wu_value('"Dew_Point"') }}          as dew_point_value,
        {{ wu_unit('"Dew_Point"') }}           as dew_point_unit,
        {{ wu_value('"Humidity"') }}           as humidity_value,
        {{ wu_unit('"Humidity"') }}            as humidity_unit,
        {{ wu_value('"Pressure"') }}           as pressure_value,
        {{ wu_unit('"Pressure"') }}            as pressure_unit,
        {{ wu_value('"Speed"') }}              as wind_speed_value,
        {{ wu_unit('"Speed"') }}               as wind_speed_unit,
        {{ wu_value('"Gust"') }}               as wind_gust_value,
        {{ wu_unit('"Gust"') }}                as wind_gust_unit,
        nullif(trim("Wind"), '')               as wind_direction_label,
        {{ wu_value('"Precip__Rate_"') }}      as precip_rate_value,
        {{ wu_unit('"Precip__Rate_"') }}       as precip_rate_unit,
        {{ wu_value('"Precip__Accum_"') }}     as precip_accum_value,
        {{ wu_unit('"Precip__Accum_"') }}      as precip_accum_unit,
        {{ to_numeric('"UV"') }}               as uv_index,
        {{ wu_value('"Solar"') }}              as solar_value,
        {{ wu_unit('"Solar"') }}               as solar_unit,

        _ab_source_file_url                    as source_file,
        _airbyte_raw_id                        as source_record_id,
        _airbyte_extracted_at                  as loaded_at
    from source

)

select
    source_file_name,
    sheet_name,
    to_date(sheet_name, 'DDMMYY')                                   as observation_date_local,
    time_text::time                                                 as observation_time_local,
    to_date(sheet_name, 'DDMMYY') + time_text::time                 as observed_at_local,

    case temperature_unit
        when '°F' then {{ fahrenheit_to_celsius('temperature_value') }}
        when '°C' then temperature_value
    end                                                             as temperature_c,
    case dew_point_unit
        when '°F' then {{ fahrenheit_to_celsius('dew_point_value') }}
        when '°C' then dew_point_value
    end                                                             as dew_point_c,
    case humidity_unit when '%' then humidity_value end             as humidity_pct,
    case pressure_unit
        when 'in' then {{ inhg_to_hpa('pressure_value') }}
        when 'hPa' then pressure_value
    end                                                             as pressure_hpa,
    case wind_speed_unit
        when 'mph' then {{ mph_to_kmh('wind_speed_value') }}
        when 'km/h' then wind_speed_value
    end                                                             as wind_speed_kmh,
    case wind_gust_unit
        when 'mph' then {{ mph_to_kmh('wind_gust_value') }}
        when 'km/h' then wind_gust_value
    end                                                             as wind_gust_kmh,
    {{ compass_to_degrees('wind_direction_label') }}                as wind_direction_deg,
    wind_direction_label,
    case precip_rate_unit
        when 'in' then {{ inch_to_mm('precip_rate_value') }}
        when 'mm' then precip_rate_value
    end                                                             as precip_rate_mm_h,
    case precip_accum_unit
        when 'in' then {{ inch_to_mm('precip_accum_value') }}
        when 'mm' then precip_accum_value
    end                                                             as precip_accum_mm,
    uv_index,
    case solar_unit when 'w/m²' then solar_value end                as solar_radiation_wm2,

    source_file,
    source_record_id,
    loaded_at
from parsed
