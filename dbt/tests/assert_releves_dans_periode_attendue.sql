-- Aucun relevé ne doit tomber hors de la période attendue de sa source (variables de
-- dbt_project.yml) : date mal lue, ou nouvelle livraison dont la période n'a pas été déclarée.
-- Chaque ligne renvoyée est un relevé hors période.

select
    releves.source,
    releves.station_id,
    releves.observed_at_local,
    periodes.period_start,
    periodes.period_end
from {{ ref('int_weather_observations_unioned') }} as releves
inner join ({{ periodes_attendues() }}) as periodes
    on periodes.source = releves.source
where releves.observed_at_local < periodes.period_start
   or releves.observed_at_local > periodes.period_end
