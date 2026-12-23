-- Dimension calendrier : un jour par ligne, du premier au dernier jour (heure locale) de la
-- période attendue des sources (variables dbt), même si un jour n'a aucun relevé. Les noms de
-- jours et de mois sont en français, sans dépendre de la langue configurée sur le serveur.
--
-- La ligne suivante place ce modèle après les contrôles bloquants de la couche intermediate : si
-- l'un d'eux échoue, dbt ne reconstruit aucune table des marts.
-- depends_on: {{ ref('int_station_daily_completeness') }}

with bounds as (

    select
        min(period_start)::date as first_day,
        max(period_end)::date   as last_day
    from ({{ periodes_attendues() }}) as periodes

),

days as (

    select generate_series(first_day, last_day, interval '1 day')::date as date_day
    from bounds

)

select
    to_char(date_day, 'YYYYMMDD')::integer                      as date_key,
    date_day,
    extract(year from date_day)::integer                        as year,
    extract(quarter from date_day)::integer                     as quarter,
    extract(month from date_day)::integer                       as month,
    (array['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet',
           'août', 'septembre', 'octobre', 'novembre', 'décembre'])[extract(month from date_day)::integer]
                                                                as month_name,
    extract(week from date_day)::integer                        as iso_week,
    extract(day from date_day)::integer                         as day_of_month,
    extract(isodow from date_day)::integer                      as day_of_week,
    (array['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'])[extract(isodow from date_day)::integer]
                                                                as day_name,
    extract(isodow from date_day) in (6, 7)                     as is_weekend
from days
