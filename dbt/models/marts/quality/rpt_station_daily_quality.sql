-- Qualité des relevés par station et par jour (jour local) : complétude, régularité, valeurs
-- manquantes. Sert aux contrôles de complétude temporelle et au reporting des taux d'erreur.
--
-- Une ligne par station et par jour de la période couverte par SA SOURCE, même si la station n'a
-- aucun relevé ce jour-là : un jour manquant apparaît avec nb_observations = 0. On utilise la
-- période de la source (et non celle de la station) pour détecter aussi un premier ou un dernier
-- jour manquant.
--
-- Relevés attendus = nombre de créneaux (selon l'intervalle attendu de la station) dans la partie
-- du jour couverte par la source : les premier et dernier jours, partiels, ne sont pas pénalisés.

with observations as (

    select
        fct.station_key,
        stations.source,
        fct.date_key,
        fct.observed_at,
        fct.observed_at_local,
        fct.temperature_c,
        fct.humidity_pct,
        fct.pressure_hpa,
        fct.wind_speed_kmh,
        fct.wind_direction_deg
    from {{ ref('fct_weather_observations') }} as fct
    inner join {{ ref('dim_weather_stations') }} as stations
        on fct.station_key = stations.station_key

),

source_periods as (

    select
        source,
        min(observed_at_local) as first_observed_local,
        max(observed_at_local) as last_observed_local
    from observations
    group by source

),

station_days as (

    select
        stations.station_key,
        stations.station_id,
        stations.station_name,
        stations.source,
        stations.expected_interval_minutes,
        dates.date_key,
        dates.date_day,
        greatest(dates.date_day::timestamp, periods.first_observed_local)                   as window_start,
        least(dates.date_day + interval '1 day' - interval '1 second', periods.last_observed_local) as window_end
    from {{ ref('dim_weather_stations') }} as stations
    inner join source_periods as periods
        on stations.source = periods.source
    inner join {{ ref('dim_date') }} as dates
        on dates.date_day between periods.first_observed_local::date and periods.last_observed_local::date

),

steps as (

    select
        station_key,
        date_key,
        round(extract(epoch from observed_at - lag(observed_at) over (
            partition by station_key order by observed_at
        )) / 60, 1)                                                 as step_minutes
    from observations

),

daily_counts as (

    select
        station_key,
        date_key,
        count(*)                                                    as nb_observations,
        count(*) filter (where temperature_c is null)               as nb_missing_temperature,
        count(*) filter (where humidity_pct is null)                as nb_missing_humidity,
        count(*) filter (where pressure_hpa is null)                as nb_missing_pressure,
        count(*) filter (where wind_speed_kmh is null)              as nb_missing_wind_speed,
        -- Par vent calme, la direction n'existe pas : seule une direction absente alors que le
        -- vent souffle est une donnée manquante.
        count(*) filter (where wind_direction_deg is null and wind_speed_kmh > 0) as nb_missing_wind_direction,
        count(*) filter (where wind_speed_kmh = 0)                  as nb_calm_observations
    from observations
    group by station_key, date_key

),

daily_steps as (

    select
        steps.station_key,
        steps.date_key,
        count(*) filter (where steps.step_minutes <> stations.expected_interval_minutes) as nb_irregular_intervals,
        max(steps.step_minutes)                                     as max_interval_minutes
    from steps
    inner join {{ ref('dim_weather_stations') }} as stations
        on steps.station_key = stations.station_key
    where steps.step_minutes is not null
    group by steps.station_key, steps.date_key

)

select
    station_days.station_key,
    station_days.date_key,
    station_days.station_id,
    station_days.station_name,
    station_days.source,
    station_days.date_day,
    station_days.expected_interval_minutes,
    case
        when station_days.window_end >= station_days.window_start
            then floor(extract(epoch from station_days.window_end - station_days.window_start)
                       / (station_days.expected_interval_minutes * 60))::integer + 1
        else 0
    end                                                             as nb_expected,
    coalesce(daily_counts.nb_observations, 0)                       as nb_observations,
    round(100.0 * coalesce(daily_counts.nb_observations, 0) / nullif(
        case
            when station_days.window_end >= station_days.window_start
                then floor(extract(epoch from station_days.window_end - station_days.window_start)
                           / (station_days.expected_interval_minutes * 60))::integer + 1
            else 0
        end, 0), 1)                                                 as completeness_pct,
    coalesce(daily_steps.nb_irregular_intervals, 0)                 as nb_irregular_intervals,
    daily_steps.max_interval_minutes,
    coalesce(daily_counts.nb_missing_temperature, 0)                as nb_missing_temperature,
    coalesce(daily_counts.nb_missing_humidity, 0)                   as nb_missing_humidity,
    coalesce(daily_counts.nb_missing_pressure, 0)                   as nb_missing_pressure,
    coalesce(daily_counts.nb_missing_wind_speed, 0)                 as nb_missing_wind_speed,
    coalesce(daily_counts.nb_missing_wind_direction, 0)             as nb_missing_wind_direction,
    coalesce(daily_counts.nb_calm_observations, 0)                  as nb_calm_observations
from station_days
left join daily_counts
    on station_days.station_key = daily_counts.station_key
    and station_days.date_key = daily_counts.date_key
left join daily_steps
    on station_days.station_key = daily_steps.station_key
    and station_days.date_key = daily_steps.date_key
