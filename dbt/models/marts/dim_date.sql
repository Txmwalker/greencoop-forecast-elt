-- Dimension calendrier : un jour par ligne, du premier au dernier jour (heure locale) couvert
-- par les relevés. Les noms de jours et de mois sont en français, sans dépendre de la langue
-- configurée sur le serveur.

with bounds as (

    select
        min(observed_at_local)::date as first_day,
        max(observed_at_local)::date as last_day
    from {{ ref('int_weather_observations_unioned') }}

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
