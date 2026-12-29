-- Démonstration, partie 3 : les questions d'un Data Scientist.
-- Dans pgAdmin : sélectionner une requête, puis F5 pour lancer seulement celle-là.

-- 1. Température de chaque station, le 5 octobre 2024
select
    s.station_name                 as station,
    round(avg(f.temperature_c), 1) as moyenne,
    min(f.temperature_c)           as mini,
    max(f.temperature_c)           as maxi
from marts.fct_weather_observations as f
join marts.dim_weather_stations as s using (station_key)
where f.date_key = 20241005
group by 1
order by 2 desc;

-- 2. Qualité des données, station par station
select
    station_name                                              as station,
    sum(nb_observations)                                      as recus,
    sum(nb_expected)                                          as attendus,
    round(100.0 * sum(nb_observations) / sum(nb_expected), 1) as completude_pct,
    sum(nb_missing_wind_direction)                            as sans_direction_du_vent
from marts.rpt_station_daily_quality
group by 1
order by 4;

-- 3. Droits du compte des Data Scientists : lire oui, supprimer non
select
    has_table_privilege('ds_reader', 'marts.fct_weather_observations', 'SELECT') as peut_lire,
    has_table_privilege('ds_reader', 'marts.fct_weather_observations', 'DELETE') as peut_supprimer;
