{# Conversions réutilisées par les modèles de staging. #}

{# Texte numérique → nombre ; texte vide ou NULL → NULL. #}
{% macro to_numeric(expression) -%}
    nullif(trim({{ expression }}), '')::numeric
{%- endmacro %}


{#
    Weather Underground : « 56.8 °F » → 56.8.
    Le nombre et l'unité sont séparés par une espace insécable (U+00A0).
#}
{% macro wu_value(column) -%}
    substring({{ column }} from '^\s*(-?[0-9]+(\.[0-9]+)?)')::numeric
{%- endmacro %}

{# Weather Underground : « 56.8 °F » → « °F ». #}
{% macro wu_unit(column) -%}
    nullif(trim(split_part({{ column }}, chr(160), 2)), '')
{%- endmacro %}


{# Conversions vers le système métrique, arrondies à 2 décimales. #}
{% macro fahrenheit_to_celsius(value) -%}
    round(({{ value }} - 32) * 5 / 9, 2)
{%- endmacro %}

{% macro mph_to_kmh(value) -%}
    round({{ value }} * 1.609344, 2)
{%- endmacro %}

{# Pouce de mercure → hectopascal. #}
{% macro inhg_to_hpa(value) -%}
    round({{ value }} * 33.8639, 2)
{%- endmacro %}

{% macro inch_to_mm(value) -%}
    round({{ value }} * 25.4, 2)
{%- endmacro %}


{# Direction du vent en points cardinaux (« NNW », « West »…) → degrés (0 = nord, 90 = est). #}
{% macro compass_to_degrees(column) -%}
    case upper(trim({{ column }}))
        when 'N' then 0 when 'NORTH' then 0
        when 'NNE' then 22.5
        when 'NE' then 45
        when 'ENE' then 67.5
        when 'E' then 90 when 'EAST' then 90
        when 'ESE' then 112.5
        when 'SE' then 135
        when 'SSE' then 157.5
        when 'S' then 180 when 'SOUTH' then 180
        when 'SSW' then 202.5
        when 'SW' then 225
        when 'WSW' then 247.5
        when 'W' then 270 when 'WEST' then 270
        when 'WNW' then 292.5
        when 'NW' then 315
        when 'NNW' then 337.5
    end
{%- endmacro %}
