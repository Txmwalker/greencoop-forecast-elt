{# Période attendue de chaque source (heure locale), lue dans les variables de dbt_project.yml.
   Une ligne par source : source, period_start, period_end. #}
{% macro periodes_attendues() -%}
    select
        'infoclimat'                                                    as source,
        cast('{{ var("infoclimat_debut") }}' as timestamp)              as period_start,
        cast('{{ var("infoclimat_fin") }}' as timestamp)                as period_end
    union all
    select
        'weather_underground',
        cast('{{ var("weather_underground_debut") }}' as timestamp),
        cast('{{ var("weather_underground_fin") }}' as timestamp)
{%- endmacro %}
