-- Toutes les stations InfoClimat attendues (variable infoclimat_stations) doivent être reçues.
-- La liste des stations vient du fichier lui-même : sans cette référence extérieure, une station
-- absente du fichier passerait inaperçue. Chaque ligne renvoyée est une station manquante.

select attendues.station_id
from (
    values
        {% for station in var('infoclimat_stations') -%}
        ('{{ station }}'){{ ',' if not loop.last }}
        {% endfor %}
) as attendues (station_id)
left join {{ ref('stg_infoclimat__stations') }} as recues
    on recues.station_id = attendues.station_id
where recues.station_id is null
