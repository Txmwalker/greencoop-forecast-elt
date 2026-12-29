# Qualité des données – Forecast 2.0

Comment la qualité des données est contrôlée automatiquement par dbt, ce que les tests ont révélé, et
ce qui a été corrigé. État au 29/12/2026 : `dbt build` → **119 réussites, 1 avertissement connu,
0 erreur** (1 seed, 11 modèles, 107 tests, et l'écriture de la fraîcheur dans les logs).

## 1. Stratégie de test

Ordre suivi : d'abord les **tests standards dbt** sur les clés, les relations et les valeurs
critiques, puis quelques **règles métier** ciblées, inspirées des contrôles classiques des données
météo (plage, cohérence interne, saut temporel, cohérence spatiale, complétude).

| Niveau | Ce qui est contrôlé | Où |
|---|---|---|
| Sources | **aucune source vide** ; l'API InfoClimat n'a renvoyé aucune erreur, statut `OK`, stations présentes ; identifiants Airbyte uniques, **date de chargement présente** | `raw` |
| Staging | relevés présents, stations InfoClimat attendues présentes, clés uniques, chaque relevé rattaché à une station connue, aucune valeur perdue à la conversion | une couche par source |
| Intermediate | **tous les contrôles métier** : plages, cohérence, valeurs critiques, sauts, cohérence spatiale, **complétude**, période attendue, part de directions du vent manquantes | **avant** la construction des marts |
| Marts | structure seulement : clés, relations, valeurs autorisées (déjà garanties par les contraintes) | tables finales |
| PostgreSQL | clés primaires, unicité, clés étrangères, NOT NULL, CHECK (voir [modele_donnees.md](modele_donnees.md)) | appliqué même sans dbt |

### Catalogue des 107 tests

| Catégorie | Nombre | Exemples |
|---|---|---|
| Non-vacuité | 4 | chaque source et chaque table de relevés contient au moins une ligne |
| Unicité | 18 | une station par identifiant, un relevé par station et par instant, un jour par station dans la table de qualité |
| Non-nullité | 39 | clés, horodatages, date de chargement, nom des stations, **valeurs critiques** (température, humidité, pression, vent) |
| Relations | 7 | relevé → station à chaque couche, faits → dimensions, qualité → dimensions |
| Valeurs autorisées | 5 | statut API `OK`, type de station, source |
| Métier : plages de valeurs | 18 | humidité 0-100 %, température -40 à 50 °C, pression 900-1 100 hPa, latitude et longitude… |
| Métier : saut entre relevés | 3 | température > 6 °C, humidité > 35 %, pression > 3 hPa en moins d'une heure (avertissement) |
| Métier : règles | 8 | point de rosée ≤ température, rafales ≥ vent moyen, pas de direction par vent calme, direction connue si le vent souffle, complétude journalière |
| Métier : tests SQL dédiés | 5 | aucune valeur perdue à la conversion, cohérence spatiale, période attendue, stations attendues, part de directions manquantes |

Par couche : 16 sur les sources, 4 sur le seed, 20 en staging, 45 en intermediate, 22 dans les marts.

### Tests métier écrits pour le projet

| Test | Fichier | Ce qu'il détecte |
|---|---|---|
| `variation_max_entre_releves` (générique, réutilisable) | `dbt/tests/generic/variation_max_entre_releves.sql` | un **saut brutal** entre deux relevés consécutifs d'une station : capteur défaillant, valeur mal saisie |
| `assert_coherence_spatiale_temperature` | `dbt/tests/assert_coherence_spatiale_temperature.sql` | deux stations à moins de 50 km dont les températures horaires diffèrent de plus de 2 °C en moyenne : unité non convertie, station mal rattachée, capteur biaisé |
| `assert_wu_conversion_sans_perte` | `dbt/tests/assert_wu_conversion_sans_perte.sql` | une valeur brute Weather Underground devenue vide après conversion |
| `completude_aucun_jour_sans_releve` / `…_au_moins_90_pct_par_jour` | `models/intermediate/_intermediate__models.yml` | une journée attendue manquante (erreur) ou incomplète (avertissement) |
| `table_non_vide` (générique, réutilisable) | `dbt/tests/generic/table_non_vide.sql` | une table sans aucune ligne, que les autres tests laissent passer |
| `assert_direction_vent_manquante_sous_seuil` | `dbt/tests/assert_direction_vent_manquante_sous_seuil.sql` | plus de 2 % de directions manquantes parmi les relevés avec du vent |
| `assert_releves_dans_periode_attendue` | `dbt/tests/assert_releves_dans_periode_attendue.sql` | un relevé daté hors de la période attendue |
| `assert_stations_infoclimat_presentes` | `dbt/tests/assert_stations_infoclimat_presentes.sql` | une station InfoClimat absente du fichier |

### Ce qu'on attend, défini à part des données reçues

Une donnée absente ne peut pas être détectée à partir des seules données reçues : si la première
journée manque, le « premier jour reçu » devient simplement le suivant. Les attentes sont donc des
**variables** dans `dbt/dbt_project.yml` : période de chaque source, stations InfoClimat, seuil de
directions manquantes. La complétude et le calendrier `dim_date` partent de ces variables.

Période attendue d'InfoClimat : du 05/10 au 07/10/2024, c'est-à-dire ce que contient le fichier
livré, alors que son nom annonce du 01 au 07/10. À corriger si un fichier complet est fourni.

### Les contrôles bloquants passent avant les tables finales

Les quatre tables des marts sont placées après le modèle `int_station_daily_completeness` et les
tests de la couche intermediate. Si un contrôle bloquant échoue, dbt n'en reconstruit **aucune** :
elles gardent leurs dernières données valides, avec leurs clés étrangères. Cette protection
suppose de lancer `dbt build`, et non `dbt run`, qui ne lance pas les tests.

Condition pour que cela marche : **toute contrainte des marts doit avoir son test en amont**. Sinon,
PostgreSQL refuse la table de faits alors que les dimensions sont déjà remplacées. En ajoutant une
contrainte dans les marts, ajouter donc aussi le test dans les sources ou l'intermediate.

### Gravité des tests

- **Erreur** (102 tests) : le build échoue et les modèles qui dépendent du test ne sont pas reconstruits.
  Les marts ne reçoivent jamais de données qui violent une règle bloquante.
- **Avertissement** (5 tests) : anomalie à examiner sans bloquer, pour des règles où une valeur
  extrême peut être réelle (sauts brusques lors d'un orage, journée partielle).
- **Seuil en proportion** : la règle « direction connue si le vent souffle » avertit dès le premier
  cas, et un second test **bloque au-delà de 2 %** des relevés avec du vent (1,66 % aujourd'hui).
  C'est un ratio, valable quel que soit le volume. Il porte sur l'ensemble : par station, La
  Madeleine (4,1 %) et Hazebrouck (3,5 %) sont au-dessus, ce que montre la section 4.
- Les lignes en défaut des tests d'avertissement sont **conservées** dans le schéma
  `dbt_test__audit` (`store_failures`), pour l'analyse.

## 2. Preuve que les tests détectent les anomalies

Chaque type de test a été vérifié en injectant l'anomalie qu'il vise dans les données brutes, puis
en restaurant les données à l'identique.

| Anomalie injectée | Résultat |
|---|---|
| Humidité à 150 % | test de plage en **échec**, marts conservés ; sans les tests, contrainte CHECK refusée par PostgreSQL |
| Journée du 04/10 supprimée à Ichtegem | test de complétude en **échec** : 0 relevé sur 288 attendus ; marts conservés (4 950 relevés) |
| Première journée absente pour les deux stations Weather Underground | test de complétude en **échec** (2 stations) |
| Les deux sources vides, ou Weather Underground seule | test de non-vacuité en **échec** |
| Fichier InfoClimat présent, mais sans relevés | test de non-vacuité du staging en **échec** |
| Une station InfoClimat absente du fichier | test des stations attendues en **échec** |
| 2,24 % de directions manquantes (78 relevés) | test du ratio en **échec** ; l'ancien seuil de 99 relevés laissait passer |
| Un relevé daté du 08/10 | test de la période attendue en **échec** |
| Une date de chargement Airbyte absente (chaque source) | test `not_null` sur la source en **échec**, aucune table finale reconstruite |
| Une station InfoClimat sans nom, ou avec une latitude de 150° | test sur l'intermediate en **échec**, aucune table finale reconstruite |
| Espace classique au lieu de l'espace insécable | valeur correctement convertie (13,44 °C) |
| Unité inconnue (`°X`) | test « aucune perte à la conversion » en **échec** |
| Pic : une température de 13 à 30 °C | test de saut en **avertissement** (2 sauts) ; les tests de plage ne le voient pas |
| Biais : +5 °C sur toute la station de La Madeleine | test de cohérence spatiale en **échec** (4 paires) ; ni les plages ni les sauts ne le voient |
| Fuseau horaire de la session modifié (UTC, New York, Tokyo) | clés des relevés identiques |

Dans tous les cas bloquants de la couche intermediate et en amont, vérifiés les 22 et 29/12/2026 sur des
copies temporaires de la base, les marts restent intacts : 4 950 relevés, 7 jours, 6 stations et
4 clés étrangères.

## 3. Analyse des résultats et anomalies corrigées

| # | Anomalie | Trouvée par | Analyse | Action |
|---|---|---|---|---|
| 1 | **Direction du vent renvoyée par vent calme** (1 431 relevés) | analyse des 88 directions manquantes, puis test `coherence_pas_de_direction_par_vent_calme` | sans vent, la direction n'a pas de sens : **0 à Hazebrouck** (convention « calme » des messages synop, qui se lirait ici « vent du nord »), girouette figée sur 337,5° à La Madeleine (805 cas sur 868) | **corrigé** : direction vidée par vent calme dans la couche intermediate ; valeur d'origine conservée dans `raw` ; test ajouté |
| 2 | **Indicateur faux** : la table de qualité comptait comme « direction manquante » les relevés par vent calme | même analyse | 30 des 88 cas étaient des vents calmes | **corrigé** : seule une direction absente alors que le vent souffle est comptée ; nombre de relevés calmes ajouté |
| 3 | **58 directions manquantes alors que le vent souffle** | test `metier_direction_vent_connue_si_vent` (avertissement) | le plus souvent par vent quasi nul (0,1 à 0,5 km/h, la girouette ne s'oriente pas) ; vraie panne à La Madeleine le 01/10 (18 relevés, vent moyen 5,3 km/h) | **conservé vide** : une direction ne s'invente pas. Suivi par avertissement, bloquant au-delà de 2 % |
| 4 | Clé des relevés dépendante du fuseau horaire | revue du mentor | texte de la date-heure dépendant de la session | **corrigé** (epoch) |
| 5 | Unité perdue avec une espace classique | revue du mentor | séparateur trop strict | **corrigé** + test anti-perte |
| 6 | Trous dans les relevés d'Ichtegem (02 et 03/10, jusqu'à 27 min) | table de qualité | relevés absents à la source | **signalé** (complétude 99,5 %) ; sous le seuil d'alerte |
| 7 | Dernier jour incomplet à Lille-Lesquin (14 relevés sur 15) | table de qualité | la station synoptique s'arrête une heure avant les autres | normal, **signalé** |
| 8 | Tous les tests passent avec des sources vides | seconde revue du mentor | un test cherche des lignes fausses : sans ligne, il n'en trouve aucune | **corrigé** : tests de non-vacuité |
| 9 | Première journée absente non détectée | seconde revue du mentor | période calculée à partir des données reçues, dans la table de qualité et dans `dim_date` | **corrigé** : périodes en variables dbt |
| 10 | Table finale déjà remplacée (4 662 relevés) quand la complétude échoue | seconde revue du mentor | le test portait sur une table construite après les faits | **corrigé** : contrôles avant les marts |
| 11 | Clés étrangères perdues après un contrôle bloquant (2 restantes sur 4) | vérification de la correction 10 | la dimension des stations était reconstruite alors que les faits étaient conservés | **corrigé** : les marts sont reconstruits ensemble ou pas du tout |
| 12 | Seuil de 2 % écrit « 99 relevés » | seconde revue du mentor | faux dès que le volume change | **corrigé** : ratio calculé en SQL |
| 13 | Date de chargement absente : dimensions remplacées, faits restés anciens, 4 clés étrangères perdues | troisième revue du mentor | la contrainte `NOT NULL` de la table de faits n'avait pas de test en amont | **corrigé** : test `not_null` sur les deux sources |
| 14 | Même défaut avec un nom de station absent ou des coordonnées impossibles : `dim_date` remplacée seule, 2 clés étrangères perdues | comparaison de toutes les contraintes des marts avec les tests en amont | contraintes de `dim_weather_stations` sans test en amont | **corrigé** : 3 tests sur `int_weather_stations_unioned` |
| 15 | Un build réussi laissait croire que les données étaient à jour | troisième revue du mentor | dbt peut réussir en retraitant les mêmes données | **corrigé** : l'âge du chargement est écrit à chaque build et suivi à part (voir [deploiement_aws.md](deploiement_aws.md)) |

## 4. Taux d'erreur par station

Source : `marts.rpt_station_daily_quality` (requête dans [modele_donnees.md](modele_donnees.md)).

| Station | Relevés reçus / attendus | Complétude | Intervalles irréguliers | Plus long trou | Direction manquante (vent > 0) |
|---|---|---|---|---|---|
| Armentières | 361 / 361 | 100 % | 0 | 10 min | 0 % |
| Bergues | 361 / 361 | 100 % | 0 | 10 min | 0 % |
| Hazebrouck | 361 / 361 | 100 % | 0 | 10 min | 3,5 % (8) |
| Lille-Lesquin | 60 / 61 | 98,4 % | 0 | 60 min | 0 % |
| La Madeleine | 1 908 / 1 908 | 100 % | 0 | 5 min | 4,1 % (43) |
| WeerstationBS (Ichtegem) | 1 899 / 1 908 | 99,5 % | 6 | 27 min | 0,4 % (7) |
| **Ensemble** | **4 950 / 4 960** | **99,8 %** | 6 | | **1,66 %** (58) |

Aucune valeur hors plage, aucun doublon, aucune valeur critique manquante, aucun saut suspect,
aucune incohérence spatiale.

## 5. Documentation et lineage

- **Site de documentation dbt** : chaque source, modèle, colonne et test, avec le **graphe de
  lineage** (bouton en bas à droite du site).
- **Couverture** : 100 % des colonnes des sources, du seed et des modèles sont décrites (227/227).
  Les définitions communes (mesures, attributs de station, traçabilité) sont écrites une seule fois
  dans `models/_docs_mesures.md` et `models/_docs_communs.md`, puis réutilisées dans toutes les
  couches : on ne les met à jour qu'à un endroit.
- **Dans PostgreSQL** : les descriptions des marts sont copiées en commentaires de tables et de
  colonnes (`persist_docs`), visibles dans pgAdmin et depuis SageMaker.
- **Cohérence du lineage vérifiée** : le staging ne lit que les sources et le seed, l'intermediate le
  staging, les marts l'intermediate (et les dimensions pour les clés étrangères) ; aucune source
  déclarée n'est inutilisée.

```powershell
.\scripts\dbt.ps1 docs generate
```

```powershell
.\scripts\dbt.ps1 docs serve --port 8082
```

Puis ouvrir <http://localhost:8082>.

## 6. Faire vivre les contrôles

1. Après chaque synchronisation Airbyte : `.\scripts\dbt.ps1 build`. Une erreur arrête la
   construction : **on ne l'ignore pas**, on corrige la donnée ou la règle, puis on relance.
2. Chaque avertissement est examiné : `select * from dbt_test__audit.<nom_du_test>` montre les
   lignes concernées. Un avertissement accepté est documenté ici (section 3).
3. À chaque nouvelle livraison de fichiers : mettre à jour les périodes attendues dans
   `dbt/dbt_project.yml`. Un oubli est signalé par le test de la période attendue.
4. Toute nouvelle règle ou colonne est décrite dans le yml du modèle, puis la documentation est
   régénérée (`docs generate`).
