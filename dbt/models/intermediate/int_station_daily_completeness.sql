-- Complétude par station et par jour local : relevés attendus et relevés reçus.
--
-- Une ligne par station et par jour de la période ATTENDUE de sa source (variables dbt), même si
-- rien n'a été reçu ce jour-là. La période ne dépend pas des données reçues : une première ou une
-- dernière journée absente est donc visible, comme une source entièrement vide.
--
-- Ce modèle est dans la couche intermediate pour que ses tests bloquent la construction des
-- marts : en cas de jour manquant, les dernières données valides restent en place.

with periodes as (

    {{ periodes_attendues() }}

),

station_days as (

    select
        stations.source,
        stations.station_id,
        stations.expected_interval_minutes,
        jours.jour::date                                                        as date_day,
        -- Les premier et dernier jours peuvent être partiels : on compte seulement leur partie
        -- couverte par la période attendue.
        greatest(jours.jour, periodes.period_start)                             as window_start,
        least(jours.jour + interval '1 day' - interval '1 second', periodes.period_end) as window_end
    from {{ ref('int_weather_stations_unioned') }} as stations
    inner join periodes
        on periodes.source = stations.source
    cross join lateral generate_series(
        date_trunc('day', periodes.period_start),
        date_trunc('day', periodes.period_end),
        interval '1 day'
    ) as jours (jour)

),

attendus as (

    select
        source,
        station_id,
        expected_interval_minutes,
        date_day,
        floor(extract(epoch from window_end - window_start) / (expected_interval_minutes * 60))::integer + 1
                                                                                as nb_expected
    from station_days

),

recus as (

    select
        source,
        station_id,
        observed_at_local::date                                                 as date_day,
        count(*)                                                                as nb_observations
    from {{ ref('int_weather_observations_unioned') }}
    group by 1, 2, 3

)

select
    attendus.source,
    attendus.station_id,
    attendus.date_day,
    attendus.expected_interval_minutes,
    attendus.nb_expected,
    coalesce(recus.nb_observations, 0)                                          as nb_observations,
    round(100.0 * coalesce(recus.nb_observations, 0) / attendus.nb_expected, 1) as completeness_pct
from attendus
left join recus
    on recus.source = attendus.source
    and recus.station_id = attendus.station_id
    and recus.date_day = attendus.date_day
