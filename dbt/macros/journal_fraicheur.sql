{# Fraîcheur des données, écrite dans les logs à la fin de chaque dbt build (on-run-end).
   Un build réussi prouve que le traitement marche, pas que les sources ont été rechargées : dbt peut
   retraiter chaque jour les mêmes données. Une ligne par source :

       FRAICHEUR <source> <heures depuis le chargement Airbyte> h, dernier releve <date UTC>

   L'âge est lu dans la table finale : c'est celui des données que les Data Scientists utilisent.
   Sur AWS, CloudWatch lit ces lignes (infra/aws/04-surveillance.yml) : ne pas changer leur forme. #}
{% macro journal_fraicheur() %}
    {%- if execute and flags.WHICH == 'build' -%}
        {%- set faits = adapter.get_relation(target.database, 'marts', 'fct_weather_observations') -%}
        {%- set stations = adapter.get_relation(target.database, 'marts', 'dim_weather_stations') -%}
        {%- if faits and stations -%}
            {%- set resultat = run_query(
                "select s.source, round(extract(epoch from now() - max(f.loaded_at)) / 3600, 1), "
                ~ "to_char(max(f.observed_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI') "
                ~ "from " ~ faits ~ " f join " ~ stations ~ " s using (station_key) group by 1 order by 1"
            ) -%}
            {%- for ligne in resultat.rows -%}
                {%- do log("FRAICHEUR " ~ ligne[0] ~ " " ~ ligne[1] ~ " h, dernier releve " ~ ligne[2], info=true) -%}
            {%- endfor -%}
        {%- else -%}
            {%- do log("FRAICHEUR inconnue : tables finales absentes", info=true) -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
