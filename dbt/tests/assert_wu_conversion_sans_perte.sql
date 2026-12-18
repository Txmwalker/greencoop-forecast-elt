-- Aucune valeur Weather Underground ne doit être perdue à la conversion.
-- Échoue si une valeur présente dans raw devient NULL dans staging : unité non reconnue,
-- séparateur inattendu, nombre illisible… Chaque ligne renvoyée est une valeur perdue.

with raw as (

    select * from {{ source('weather_underground', 'weather_underground') }}

),

stg as (

    select * from {{ ref('stg_weather_underground__observations') }}

),

valeurs as (

    select
        raw._ab_source_file_url,
        raw."Time"                      as heure,
        mesure.colonne,
        mesure.valeur_brute,
        mesure.convertie_est_null
    from raw
    inner join stg
        on stg.source_record_id = raw._airbyte_raw_id
    cross join lateral (
        values
            ('Temperature',    raw."Temperature",    stg.temperature_c is null),
            ('Dew Point',      raw."Dew_Point",      stg.dew_point_c is null),
            ('Humidity',       raw."Humidity",       stg.humidity_pct is null),
            ('Pressure',       raw."Pressure",       stg.pressure_hpa is null),
            ('Speed',          raw."Speed",          stg.wind_speed_kmh is null),
            ('Gust',           raw."Gust",           stg.wind_gust_kmh is null),
            ('Wind',           raw."Wind",           stg.wind_direction_deg is null),
            ('Precip. Rate.',  raw."Precip__Rate_",  stg.precip_rate_mm_h is null),
            ('Precip. Accum.', raw."Precip__Accum_", stg.precip_accum_mm is null),
            ('UV',             raw."UV",             stg.uv_index is null),
            ('Solar',          raw."Solar",          stg.solar_radiation_wm2 is null)
    ) as mesure (colonne, valeur_brute, convertie_est_null)

)

select
    _ab_source_file_url,
    heure,
    colonne,
    valeur_brute
from valeurs
where nullif(btrim(valeur_brute, ' ' || chr(9) || chr(160)), '') is not null
  and convertie_est_null
