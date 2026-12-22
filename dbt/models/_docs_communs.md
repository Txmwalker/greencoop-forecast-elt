{# Descriptions communes des attributs de station et des colonnes de traçabilité, réutilisées dans
   le seed, le staging, l'intermediate et les marts avec {{ doc('nom') }}. #}

{% docs station_id %}
Identifiant de la station chez sa source (ex. 07015 pour Lille-Lesquin chez InfoClimat, ILAMAD25
pour La Madeleine chez Weather Underground).
{% enddocs %}

{% docs station_name %}
Nom de la station.
{% enddocs %}

{% docs source %}
Source des données : `infoclimat` ou `weather_underground`.
{% enddocs %}

{% docs station_type %}
Type de station : `amateur` (semi-professionnelle) ou `officielle` (station synoptique).
{% enddocs %}

{% docs source_station_type %}
Type de station tel que nommé par sa source : `static` (réseau amateur StatIC d'InfoClimat), `synop`
(station officielle) ou `personal weather station` (Weather Underground).
{% enddocs %}

{% docs city %}
Ville de la station (fournie pour les stations Weather Underground).
{% enddocs %}

{% docs state %}
Région ou État ; « -/- » (non renseigné) pour les stations Weather Underground, donc vide.
{% enddocs %}

{% docs country %}
Code pays ISO de la station (FR, BE).
{% enddocs %}

{% docs latitude %}
Latitude de la station, en degrés décimaux (nord positif).
{% enddocs %}

{% docs longitude %}
Longitude de la station, en degrés décimaux (est positif).
{% enddocs %}

{% docs elevation_m %}
Altitude de la station, en mètres (Weather Underground : unité supposée).
{% enddocs %}

{% docs timezone %}
Fuseau horaire de la station (ex. Europe/Paris), utilisé pour convertir ses heures locales en UTC et
calculer le jour local.
{% enddocs %}

{% docs expected_interval_minutes %}
Intervalle attendu entre deux relevés de la station, en minutes : 5 (Weather Underground), 10
(StatIC), 60 (station synoptique). Référence des contrôles de complétude.
{% enddocs %}

{% docs hardware %}
Matériel de la station (métadonnée Weather Underground fournie par GreenAndCoop).
{% enddocs %}

{% docs software %}
Logiciel de la station (métadonnée Weather Underground fournie par GreenAndCoop).
{% enddocs %}

{% docs data_provider %}
Fournisseur des données (infoclimat.fr, wunderground.com).
{% enddocs %}

{% docs license %}
Licence des données (InfoClimat : CC BY).
{% enddocs %}

{% docs license_url %}
Lien vers le texte de la licence des données.
{% enddocs %}

{% docs metadata_url %}
Page de métadonnées de la station chez InfoClimat.
{% enddocs %}

{% docs source_file %}
Chemin du fichier source dans le bucket S3 (Weather Underground : CSV d'une feuille Excel, donc d'un
jour). Vide pour InfoClimat, dont le JSON est chargé en un seul enregistrement.
{% enddocs %}

{% docs source_record_id %}
Identifiant Airbyte (`_airbyte_raw_id`) de l'enregistrement brut d'origine, pour remonter à `raw`.
{% enddocs %}

{% docs loaded_at %}
Date et heure du chargement par Airbyte (`_airbyte_extracted_at`) ; sert à mesurer le délai de mise
à disposition.
{% enddocs %}

{% docs _airbyte_meta %}
Anomalies rencontrées par Airbyte pendant le chargement (valeur tronquée, type invalide…).
`{"changes": []}` signifie qu'aucune valeur n'a été modifiée.
{% enddocs %}

{% docs _airbyte_generation_id %}
Numéro de génération de la synchronisation Airbyte qui a écrit la ligne.
{% enddocs %}
