{#
    Test générique de non-vacuité : échoue si la table ne contient aucune ligne.
    Les autres tests cherchent des lignes en erreur : sur une table vide, ils n'en trouvent
    aucune et passent tous. Celui-ci est le seul à voir qu'il n'y a rien.
#}
{% test table_non_vide(model) %}

select 'aucune ligne' as probleme
where not exists (select 1 from {{ model }})

{% endtest %}
