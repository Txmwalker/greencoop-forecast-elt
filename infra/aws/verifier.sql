-- Vérification de la base sur AWS, avec le compte en lecture seule des Data Scientists.
-- Lancée par : .\infra\aws\deploy.ps1 verifier
-- Ce compte ne voit pas les données brutes (schéma raw) : c'est voulu.
\pset footer off
\echo == Nombre de lignes ==
select 'dim_weather_stations' as "table", count(*) as lignes from marts.dim_weather_stations
union all select 'dim_date', count(*) from marts.dim_date
union all select 'fct_weather_observations', count(*) from marts.fct_weather_observations
order by 1;

\echo == Relevés par source ==
select s.source, count(distinct s.station_key) as stations, count(*) as releves,
       round(avg(f.temperature_c)::numeric, 2) as temperature_moyenne
from marts.fct_weather_observations f
join marts.dim_weather_stations s using (station_key)
group by 1 order by 1;

\echo == Délai entre le chargement par Airbyte et maintenant ==
select max(loaded_at) as dernier_chargement,
       date_trunc('second', now() - max(loaded_at)) as delai
from marts.fct_weather_observations;

\echo == Temps de réponse des requêtes types (ms) ==
select station_key as station, date_key as jour from marts.fct_weather_observations order by 1, 2 limit 1 \gset
\timing on
\echo -- 1. Une station, une journée
select count(*) from marts.fct_weather_observations f
where f.station_key = :'station' and f.date_key = :'jour';
\echo -- 2. Moyennes par station et par jour
select count(*) from (
    select station_key, date_key, avg(temperature_c), max(wind_gust_kmh), avg(humidity_pct)
    from marts.fct_weather_observations group by 1, 2) t;
\echo -- 3. Lecture complète du modèle en étoile
select count(f.temperature_c) from marts.fct_weather_observations f
join marts.dim_weather_stations s using (station_key)
join marts.dim_date d using (date_key);
\timing off

\echo == Écriture avec le compte en lecture seule : doit être refusée ==
\set ON_ERROR_STOP off
delete from marts.fct_weather_observations;
\echo == Fin ==
