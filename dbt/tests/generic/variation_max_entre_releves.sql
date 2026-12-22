{#
    Test générique « de saut » : signale chaque relevé dont la valeur s'écarte de plus de
    `max_variation` du relevé précédent de la même série (même station), quand les deux relevés
    sont espacés d'au plus `max_gap_minutes`. Un tel saut trahit en général un capteur défaillant
    ou une valeur mal saisie, même si chaque valeur prise seule reste dans sa plage.

    Utilisation (yml) :
      - variation_max_entre_releves:
          arguments:
            max_variation: 6
            partition_by: station_key     (par défaut)
            order_by: observed_at         (par défaut)
            max_gap_minutes: 60           (par défaut)
#}
{% test variation_max_entre_releves(model, column_name, max_variation, partition_by='station_key', order_by='observed_at', max_gap_minutes=60) %}

with series as (

    select
        {{ partition_by }}                                                      as serie,
        {{ order_by }}                                                          as instant,
        lag({{ order_by }}) over (partition by {{ partition_by }} order by {{ order_by }})        as instant_precedent,
        {{ column_name }}                                                       as valeur,
        lag({{ column_name }}) over (partition by {{ partition_by }} order by {{ order_by }})     as valeur_precedente
    from {{ model }}

)

select
    serie,
    instant_precedent,
    instant,
    valeur_precedente,
    valeur,
    abs(valeur - valeur_precedente) as variation
from series
where valeur is not null
  and valeur_precedente is not null
  and instant - instant_precedent <= interval '{{ max_gap_minutes }} minutes'
  and abs(valeur - valeur_precedente) > {{ max_variation }}

{% endtest %}
