-- Test métier de cohérence spatiale : deux stations proches (moins de 50 km) doivent mesurer des
-- températures voisines. Pour chaque paire, on compare les moyennes horaires sur les heures
-- communes (au moins 24) : un écart moyen de plus de 2 °C trahit une erreur grossière (unité non
-- convertie, station mal rattachée, capteur défaillant…).
-- Écarts moyens mesurés aujourd'hui : de 0,47 à 1,13 °C selon les paires.
-- Chaque ligne renvoyée est une paire de stations incohérente.

with stations as (

    select station_id, station_name, latitude, longitude
    from {{ ref('int_weather_stations_unioned') }}

),

paires as (

    select
        a.station_id                                    as station_a,
        b.station_id                                    as station_b,
        a.station_name || ' / ' || b.station_name       as paire,
        -- distance à vol d'oiseau (formule de haversine), en km
        2 * 6371 * asin(sqrt(
            power(sin(radians(b.latitude - a.latitude) / 2), 2)
            + cos(radians(a.latitude)) * cos(radians(b.latitude))
              * power(sin(radians(b.longitude - a.longitude) / 2), 2)
        ))                                              as distance_km
    from stations as a
    inner join stations as b
        on a.station_id < b.station_id

),

moyennes_horaires as (

    select
        station_id,
        date_trunc('hour', observed_at)                 as heure,
        avg(temperature_c)                              as temperature_c
    from {{ ref('int_weather_observations_unioned') }}
    group by 1, 2

),

ecarts as (

    select
        paires.paire,
        round(paires.distance_km::numeric, 1)           as distance_km,
        count(*)                                        as heures_communes,
        round(avg(abs(a.temperature_c - b.temperature_c)), 2) as ecart_moyen_c
    from paires
    inner join moyennes_horaires as a
        on a.station_id = paires.station_a
    inner join moyennes_horaires as b
        on b.station_id = paires.station_b
        and b.heure = a.heure
    where paires.distance_km < 50
    group by 1, 2

)

select *
from ecarts
where heures_communes >= 24
  and ecart_moyen_c > 2
