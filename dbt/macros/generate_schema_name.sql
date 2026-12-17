{#
    Par défaut, dbt préfixe le schéma personnalisé par celui du profil (« analytics_staging »).
    On veut des schémas lisibles, un par couche : staging, intermediate, marts, seeds.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
