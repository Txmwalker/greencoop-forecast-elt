-- La part de relevés sans direction du vent, parmi les relevés où le vent souffle, doit rester
-- sous le seuil seuil_direction_vent_manquante_pct (variable dbt, 2 %).
-- C'est un ratio, et non un nombre de lignes : la règle reste valable si le volume change. Les
-- relevés par vent calme sont exclus du calcul, car ils n'ont pas de direction.
-- Renvoie une ligne, avec le taux calculé, si le seuil est dépassé.

with releves_avec_vent as (

    select
        count(*)                                                as nb_avec_vent,
        count(*) filter (where wind_direction_deg is null)      as nb_sans_direction
    from {{ ref('int_weather_observations_unioned') }}
    where wind_speed_kmh > 0

)

select
    nb_sans_direction,
    nb_avec_vent,
    round(100.0 * nb_sans_direction / nb_avec_vent, 2)          as taux_pct
from releves_avec_vent
where nb_avec_vent > 0
  and 100.0 * nb_sans_direction / nb_avec_vent > {{ var('seuil_direction_vent_manquante_pct') }}
