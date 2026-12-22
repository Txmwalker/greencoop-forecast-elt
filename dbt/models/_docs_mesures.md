{# Descriptions communes des mesures météo, réutilisées par les couches intermediate et marts
   avec {{ doc('nom') }} : une seule définition à maintenir. #}

{% docs temperature_c %}
Température de l'air, en °C (Weather Underground : converti depuis °F).
{% enddocs %}

{% docs dew_point_c %}
Point de rosée, en °C : température à laquelle l'air serait saturé en eau. Toujours inférieur ou égal
à la température.
{% enddocs %}

{% docs humidity_pct %}
Humidité relative de l'air, en % (0 à 100).
{% enddocs %}

{% docs pressure_hpa %}
Pression atmosphérique ramenée au niveau de la mer, en hPa (Weather Underground : converti depuis
les pouces de mercure).
{% enddocs %}

{% docs wind_speed_kmh %}
Vitesse moyenne du vent, en km/h (Weather Underground : converti depuis mph). 0 = vent calme.
{% enddocs %}

{% docs wind_gust_kmh %}
Vitesse des rafales, en km/h (Weather Underground : converti depuis mph).
{% enddocs %}

{% docs wind_direction_deg %}
Direction d'où vient le vent, en degrés (0 = nord, 90 = est). Weather Underground : déduite du point
cardinal (NNW → 337,5). **Vide par vent calme** (vitesse nulle) : la direction renvoyée par le
capteur n'a alors pas de sens (0 de convention, girouette figée) ; la valeur d'origine reste dans raw.
Peut aussi être vide quand le capteur ne l'a pas fournie.
{% enddocs %}

{% docs precip_1h_mm %}
Précipitations tombées sur la dernière heure, en mm. InfoClimat uniquement.
{% enddocs %}

{% docs precip_3h_mm %}
Précipitations tombées sur les 3 dernières heures, en mm. InfoClimat uniquement.
{% enddocs %}

{% docs precip_rate_mm_h %}
Intensité instantanée de la pluie, en mm/h (converti depuis des pouces par heure). Weather
Underground uniquement.
{% enddocs %}

{% docs precip_accum_mm %}
Cumul de pluie depuis minuit (heure locale), en mm (converti depuis des pouces). Weather Underground
uniquement.
{% enddocs %}

{% docs uv_index %}
Indice UV. Weather Underground uniquement.
{% enddocs %}

{% docs solar_radiation_wm2 %}
Rayonnement solaire, en W/m². Weather Underground uniquement.
{% enddocs %}

{% docs visibility_m %}
Visibilité horizontale, en mètres. Station synoptique (Lille-Lesquin) uniquement.
{% enddocs %}

{% docs cloud_cover_octas %}
Nébulosité : part du ciel couverte par les nuages, en octas (0 = ciel clair, 8 = couvert, 9 = ciel
invisible). Station synoptique uniquement.
{% enddocs %}

{% docs snow_depth_cm %}
Hauteur de neige au sol, en cm. Station synoptique uniquement.
{% enddocs %}

{% docs present_weather_code %}
Code du « temps présent » selon la nomenclature de l'Organisation météorologique mondiale (pluie,
brouillard, orage…). Station synoptique uniquement.
{% enddocs %}
