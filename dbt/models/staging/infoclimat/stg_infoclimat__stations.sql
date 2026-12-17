-- Une ligne par station InfoClimat, extraite du tableau JSON `stations`.

with source as (

    select
        stations,
        _airbyte_extracted_at
    from {{ source('infoclimat', 'infoclimat') }}

),

stations as (

    select
        station.value as station,
        source._airbyte_extracted_at
    from source
    cross join lateral jsonb_array_elements(source.stations) as station(value)

)

select
    station ->> 'id'                          as station_id,
    station ->> 'name'                        as station_name,
    station ->> 'type'                        as source_station_type,  -- static (amateur) ou synop (officielle)
    (station ->> 'latitude')::numeric         as latitude,
    (station ->> 'longitude')::numeric        as longitude,
    (station ->> 'elevation')::numeric        as elevation_m,
    station #>> '{license,source}'            as data_provider,
    station #>> '{license,license}'           as license,
    station #>> '{license,url}'               as license_url,
    station #>> '{license,metadonnees}'       as metadata_url,
    _airbyte_extracted_at                     as loaded_at
from stations
