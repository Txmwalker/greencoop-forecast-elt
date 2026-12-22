# Qualité des données – Forecast 2.0

Comment la qualité des données est contrôlée automatiquement par dbt, ce que les tests ont révélé, et
ce qui a été corrigé. État au 18/12/2026 : `dbt build` → **104 réussites, 1 avertissement connu,
0 erreur** (1 seed, 10 modèles, 94 tests).

## 1. Stratégie de test

Ordre suivi : d'abord les **tests standards dbt** sur les clés, les relations et les valeurs
critiques, puis quelques **règles métier** ciblées, inspirées des contrôles classiques des données
météo (plage, cohérence interne, saut temporel, cohérence spatiale, complétude).

| Niveau | Ce qui est contrôlé | Où |
|---|---|---|
| Sources | l'API InfoClimat n'a renvoyé aucune erreur, statut `OK`, stations présentes ; identifiants Airbyte uniques | `raw` |
| Staging | clés uniques, chaque relevé rattaché à une station connue, aucune valeur perdue à la conversion | une couche par source |
| Intermediate | **règles métier** sur les deux sources réunies : plages, cohérence entre mesures | avant la construction des marts |
| Marts | clés, relations faits → dimensions, valeurs critiques, sauts entre relevés, cohérence spatiale, complétude | tables finales |
| PostgreSQL | clés primaires, unicité, clés étrangères, NOT NULL, CHECK (voir [modele_donnees.md](modele_donnees.md)) | appliqué même sans dbt |

### Catalogue des 94 tests

| Catégorie | Nombre | Exemples |
|---|---|---|
| Unicité | 17 | une station par identifiant, un relevé par station et par instant, un jour par station dans la table de qualité |
| Non-nullité | 36 | clés, horodatages, **valeurs critiques** (température, humidité, pression, vent) |
| Relations | 7 | relevé → station à chaque couche, faits → dimensions, qualité → dimensions |
| Valeurs autorisées | 5 | statut API `OK`, type de station, source |
| Métier : plages de valeurs | 16 | humidité 0-100 %, température -40 à 50 °C, pression 900-1 100 hPa… |
| Métier : saut entre relevés | 3 | température > 6 °C, humidité > 35 %, pression > 3 hPa en moins d'une heure (avertissement) |
| Métier : règles | 8 | point de rosée ≤ température, rafales ≥ vent moyen, pas de direction par vent calme, direction connue si le vent souffle, complétude journalière |
| Métier : tests SQL dédiés | 2 | aucune valeur perdue à la conversion, cohérence spatiale des températures |

Par couche : 12 sur les sources, 4 sur le seed, 17 en staging, 28 en intermediate, 33 dans les marts.

### Tests métier écrits pour le projet

| Test | Fichier | Ce qu'il détecte |
|---|---|---|
| `variation_max_entre_releves` (générique, réutilisable) | `dbt/tests/generic/variation_max_entre_releves.sql` | un **saut brutal** entre deux relevés consécutifs d'une station : capteur défaillant, valeur mal saisie |
| `assert_coherence_spatiale_temperature` | `dbt/tests/assert_coherence_spatiale_temperature.sql` | deux stations à moins de 50 km dont les températures horaires diffèrent de plus de 2 °C en moyenne : unité non convertie, station mal rattachée, capteur biaisé |
| `assert_wu_conversion_sans_perte` | `dbt/tests/assert_wu_conversion_sans_perte.sql` | une valeur brute Weather Underground devenue vide après conversion |
| `completude_aucun_jour_sans_releve` / `…_au_moins_90_pct_par_jour` | `models/marts/quality/_quality__models.yml` | une journée manquante (erreur) ou incomplète (avertissement) |

### Gravité des tests

- **Erreur** (89 tests) : le build échoue et les modèles qui dépendent du test ne sont pas reconstruits.
  Les marts ne reçoivent jamais de données qui violent une règle bloquante.
- **Avertissement** (5 tests) : anomalie à examiner sans bloquer, pour des règles où une valeur
  extrême peut être réelle (sauts brusques lors d'un orage, journée partielle).
- **Seuil** : la règle « direction connue si le vent souffle » avertit dès le premier cas et
  **devient bloquante au-delà de 99 relevés** (2 % des données).
- Les lignes en défaut des tests d'avertissement sont **conservées** dans le schéma
  `dbt_test__audit` (`store_failures`), pour l'analyse.

## 2. Preuve que les tests détectent les anomalies

Chaque type de test a été vérifié en injectant l'anomalie qu'il vise dans les données brutes, puis
en restaurant les données à l'identique.

| Anomalie injectée | Résultat |
|---|---|
| Humidité à 150 % | test de plage en **échec**, marts non reconstruits ; sans les tests, contrainte CHECK refusée par PostgreSQL |
| Journée du 04/10 supprimée à Ichtegem | test de complétude en **échec** : « 0 relevé sur 288 attendus » |
| Espace classique au lieu de l'espace insécable | valeur correctement convertie (13,44 °C) |
| Unité inconnue (`°X`) | test « aucune perte à la conversion » en **échec** |
| Pic : une température de 13 à 30 °C | test de saut en **avertissement** (2 sauts) ; les tests de plage ne le voient pas |
| Biais : +5 °C sur toute la station de La Madeleine | test de cohérence spatiale en **échec** (4 paires) ; ni les plages ni les sauts ne le voient |
| Fuseau horaire de la session modifié (UTC, New York, Tokyo) | clés des relevés identiques |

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
- **Couverture** : 100 % des colonnes des sources, du seed et des modèles sont décrites (220/220).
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
3. Toute nouvelle règle ou colonne est décrite dans le yml du modèle, puis la documentation est
   régénérée (`docs generate`).
