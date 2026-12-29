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

\echo == Fraîcheur : dernier chargement par Airbyte et dernier relevé, par source ==
select s.source, max(f.loaded_at) as dernier_chargement,
       date_trunc('second', now() - max(f.loaded_at)) as age_du_chargement,
       max(f.observed_at) as dernier_releve
from marts.fct_weather_observations f
join marts.dim_weather_stations s using (station_key)
group by 1 order by 1;

\echo == Temps des requêtes types, mesuré par PostgreSQL (EXPLAIN ANALYZE) ==
-- EXPLAIN ANALYZE exécute la vraie requête et affiche son plan et son temps. Ne pas compter les
-- lignes d'une sous-requête à la place : PostgreSQL verrait que les moyennes ne servent à rien et
-- ne les calculerait pas (elles apparaissent alors en NULL dans le plan).
-- Le temps à lire est « Execution Time » ; il ne comprend pas le trajet sur le réseau.
select station_key as station, date_key as jour from marts.fct_weather_observations order by 1, 2 limit 1 \gset
\pset tuples_only on
\echo -- 1. Une station, une journée : moyenne par heure
explain (analyze, costs off)
select date_trunc('hour', f.observed_at_local), avg(f.temperature_c), max(f.wind_gust_kmh)
from marts.fct_weather_observations f
where f.station_key = :'station' and f.date_key = :'jour'
group by 1;
\echo -- 2. Moyennes par station et par jour
explain (analyze, costs off)
select f.station_key, f.date_key, avg(f.temperature_c), max(f.wind_gust_kmh), avg(f.humidity_pct)
from marts.fct_weather_observations f
group by 1, 2;
\echo -- 3. Schéma en étoile complet : moyennes par station et par jour de la semaine
explain (analyze, costs off)
select s.station_name, d.day_name, avg(f.temperature_c), avg(f.humidity_pct), avg(f.pressure_hpa)
from marts.fct_weather_observations f
join marts.dim_weather_stations s using (station_key)
join marts.dim_date d using (date_key)
group by 1, 2;
\pset tuples_only off

\echo == Suppression avec le compte en lecture seule : doit être refusée ==
-- Dans une transaction toujours annulée (ROLLBACK) : même si les droits étaient mal réglés et la
-- suppression acceptée, aucune ligne ne serait perdue.
\set ON_ERROR_STOP off
begin;
delete from marts.fct_weather_observations;
\set refus :SQLSTATE
rollback;
\set ON_ERROR_STOP on
-- 42501 = « droits insuffisants ». Toute autre réponse est un problème : le script s'arrête en erreur.
select :'refus' = '42501' as refusee \gset
\if :refusee
  \echo OK : suppression refusée, droits insuffisants
\else
  \echo PROBLÈME : suppression non refusée (code :refus). Annulée, aucune ligne perdue.
  do $$ begin raise exception 'vérifier les droits du compte des Data Scientists'; end $$;
\endif
\echo == Fin ==
