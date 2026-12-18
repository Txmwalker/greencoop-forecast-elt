-- Toutes les stations, InfoClimat et Weather Underground, avec les mêmes colonnes.
-- Une information absente d'une source reste NULL (ex. matériel et logiciel pour InfoClimat).

with infoclimat as (

    select
        'infoclimat'                                                    as source,
        station_id,
        station_name,
        case source_station_type when 'synop' then 'officielle' else 'amateur' end as station_type,
        source_station_type,
        cast(null as text)                                              as city,
        cast(null as text)                                              as state,
        'FR'                                                            as country,
        latitude,
        longitude,
        elevation_m,
        'Europe/Paris'                                                  as timezone,
        -- Rythme observé dans les données : 1 h pour la station synoptique, 10 min pour StatIC
        case source_station_type when 'synop' then 60 else 10 end       as expected_interval_minutes,
        cast(null as text)                                              as hardware,
        cast(null as text)                                              as software,
        data_provider,
        license,
        license_url,
        metadata_url
    from {{ ref('stg_infoclimat__stations') }}

),

weather_underground as (

    select
        'weather_underground'                                           as source,
        station_id,
        station_name,
        'amateur'                                                       as station_type,
        'personal weather station'                                      as source_station_type,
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
        'wunderground.com'                                              as data_provider,
        cast(null as text)                                              as license,
        cast(null as text)                                              as license_url,
        cast(null as text)                                              as metadata_url
    from {{ ref('stg_weather_underground__stations') }}

)

select * from infoclimat
union all
select * from weather_underground
