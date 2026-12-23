-- Qualité des relevés par station et par jour (jour local) : complétude, régularité, valeurs
-- manquantes. Sert au suivi et au reporting des taux d'erreur.
--
-- Les relevés attendus et reçus viennent de int_station_daily_completeness : c'est là, avant la
-- construction des marts, que les contrôles de complétude bloquent. Une ligne existe pour chaque
-- jour de la période attendue de la source, même sans aucun relevé.

with observations as (

    select
        station_key,
        date_key,
        observed_at,
        temperature_c,
        humidity_pct,
        pressure_hpa,
        wind_speed_kmh,
        wind_direction_deg
    from {{ ref('fct_weather_observations') }}

),

station_days as (

    select
        stations.station_key,
        dates.date_key,
        stations.station_id,
        stations.station_name,
        stations.source,
        completeness.date_day,
        completeness.expected_interval_minutes,
        completeness.nb_expected,
        completeness.nb_observations,
        completeness.completeness_pct
    from {{ ref('int_station_daily_completeness') }} as completeness
    inner join {{ ref('dim_weather_stations') }} as stations
        on stations.source = completeness.source
        and stations.station_id = completeness.station_id
    inner join {{ ref('dim_date') }} as dates
        on dates.date_day = completeness.date_day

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
    station_days.nb_expected,
    station_days.nb_observations,
    station_days.completeness_pct,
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
