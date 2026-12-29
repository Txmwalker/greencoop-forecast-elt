# Déploiement sur AWS – Forecast 2.0

Passage de la plateforme locale (Docker) à AWS. Région : `eu-north-1` (Stockholm).

## 1. Architecture cible

| En local | Sur AWS | Rôle |
|---|---|---|
| PostgreSQL (Docker) | **Amazon RDS** | la base, sauvegardée automatiquement, sans accès depuis Internet |
| Airbyte (abctl) | **Amazon EC2** + abctl | charge les fichiers de S3 dans RDS |
| `dbt build` à la main | **Amazon ECS** (tâche planifiée) | transforme et teste les données, puis s'arrête |
| `.env` | **AWS Secrets Manager** | mots de passe, jamais écrits dans le code |
| logs dans le terminal | **Amazon CloudWatch** | logs d'Airbyte et de dbt, métriques, alertes |

## 2. Budget

Compte en Free plan. Aucune facturation, mais **le compte se ferme quand les crédits sont épuisés**, et
au plus tard le 11 juin 2027. Crédits au 23/12/2026 : 140 $, dont 40 $ offerts pour la création du
budget et de la base.

Tarifs de Stockholm, relevés dans la liste de prix d'AWS le 23/12/2026 :

| Ressource | Prix | Par mois |
|---|---|---|
| Base RDS `db.t4g.micro` | 0,016 $ / heure | 11,68 $ |
| Stockage de la base, 20 Go | 0,12 $ / Go | 2,40 $ |
| 4 mots de passe dans Secrets Manager | 0,40 $ chacun | 1,60 $ |
| Tâche dbt, quelques minutes par jour | 0,032 $ / heure | moins de 0,10 $ avec l'image et les logs |
| Machine d'Airbyte `m7i-flex.large` | 0,10175 $ / heure | 74 $ si elle reste allumée |
| Disque de la machine d'Airbyte | 0,0836 $ / Go | 3,34 $ pour 40 Go, même éteinte |

- **Environ 20 $ par mois** si la machine d'Airbyte est éteinte après chaque utilisation, contre une
  centaine si elle reste allumée. Par sécurité, elle s'éteint seule tous les soirs à 23 h.
- Toutes les ressources sont à supprimer après la soutenance.
- Un budget AWS envoie un e-mail à 15, 24 et 30 $ consommés dans le mois. L'adresse doit d'abord
  être confirmée depuis l'e-mail envoyé par AWS.

## 3. L'image dbt

La même image Docker sert en local et sur AWS : ce qui est testé est ce qui sera déployé.

| Fichier | Rôle |
|---|---|
| `docker/dbt/Dockerfile` | dbt, ses paquets, les certificats de RDS ; lance `dbt build` par défaut |
| `.dockerignore` | n'autorise que les fichiers utiles : `.env` ne peut pas entrer dans l'image |
| `docker/postgres/init/01-init.sh` | crée les rôles et le schéma `raw`, en local comme sur RDS |

Choix de sécurité : aucun secret dans l'image, conteneur sans droits administrateur, connexion à la
base chiffrée avec vérification du certificat (`verify-full`).

```powershell
docker compose run --rm --build dbt
```

### Tests en local avant le déploiement

Face à une base PostgreSQL 17 temporaire qui imite RDS : administrateur **non superutilisateur**,
connexion chiffrée obligatoire.

| Test | Résultat |
|---|---|
| Ancien script d'initialisation | **échec** (`must be able to SET ROLE "airbyte_loader"`) : corrigé |
| Nouveau script, lancé deux fois | OK les deux fois |
| Chargement avec le compte d'Airbyte, puis `dbt build` | 113 réussites, 1 avertissement connu, 0 erreur |
| `ds_reader` lit les marts | OK, 4 950 relevés |
| `ds_reader` essaie de supprimer | refusé |
| Connexion sans chiffrement | refusée |
| Certificat d'une autre autorité | refusé |
| Source vidée | le conteneur s'arrête avec le **code 1**, les marts gardent 4 950 relevés |
| Base locale habituelle et installation neuve | OK |

Le code de sortie compte : c'est lui qui dira à AWS qu'une exécution a échoué, et déclenchera l'alerte.

## 4. Se connecter à AWS depuis le poste

Outils (installateurs signés par Amazon) : AWS CLI 2.44.7 et le plugin Session Manager 1.2.936.0, qui
ouvre l'interface d'Airbyte sans l'exposer sur Internet.

```powershell
aws login --profile greencoop --region eu-north-1
```

La connexion se fait dans le navigateur. Les accès obtenus sont **temporaires** (12 heures au plus
avant de se reconnecter) : aucune clé d'accès permanente n'est créée. Pour les effacer du poste :
`aws logout --profile greencoop`.

Si CloudFormation refuse une mise à jour avec `The security token included in the request is invalid`,
refaire `aws login`. Le piège : avec une connexion trop ancienne, les autres commandes `aws` peuvent encore
marcher. AWS remet l'ancienne version en place, rien n'est cassé.

## 5. La base de données (RDS)

Tout est décrit dans `infra/aws/01-base.yml` (CloudFormation) et déployé par un script :

```powershell
.\infra\aws\deploy.ps1 budget -Email <adresse>
.\infra\aws\deploy.ps1 base
```

| Sujet | Choix |
|---|---|
| Accès | aucune adresse publique ; seuls Airbyte et dbt peuvent joindre la base |
| Chiffrement | données chiffrées sur le disque, connexions chiffrées obligatoires |
| Mots de passe | générés par AWS dans Secrets Manager ; celui de l'administrateur est renouvelé par RDS |
| Sauvegardes | chaque nuit, conservées 1 jour, avec retour possible à un instant précis ; dernière copie gardée si la pile est supprimée. Le Free plan refuse 7 jours : à compléter par AWS Backup |
| Suivi | logs PostgreSQL dans CloudWatch, requêtes de plus d'une seconde, analyse sur 7 jours |
| Disponibilité | une seule zone, pour le coût. En production : copie de secours dans une autre zone (Multi-AZ) |

### Vérifications après la création (23/12/2026)

| Contrôle | Résultat |
|---|---|
| État de la base | disponible, PostgreSQL 17.9 |
| Accès public | désactivé ; le nom de la base donne une adresse privée |
| Connexion depuis un poste sur Internet | impossible |
| Règles entrantes | port 5432, pour Airbyte et dbt seulement |
| Données chiffrées sur le disque | oui |
| Première sauvegarde automatique | faite, chiffrée |

## 6. dbt planifié (ECS)

Décrit dans `infra/aws/02-dbt.yml`.

```powershell
.\infra\aws\deploy.ps1 dbt           # dépôt d'images, tâches, planification (désactivée à la création)
.\infra\aws\deploy.ps1 image         # construit l'image et l'envoie
.\infra\aws\deploy.ps1 lancer-init   # crée les comptes de la base, une seule fois
.\infra\aws\deploy.ps1 lancer-dbt -Commande debug   # vérifie la connexion à la base
.\infra\aws\deploy.ps1 lancer-dbt    # lance dbt build tout de suite
.\infra\aws\deploy.ps1 dbt -Planification ENABLED   # après le premier chargement d'Airbyte
```

| Sujet | Choix |
|---|---|
| Exécution | Fargate : AWS fournit la machine le temps de la tâche, puis la reprend |
| Taille | 0,5 processeur et 1 Go. Testée en local avec ces limites : 54 s, 186 Mo utilisés |
| Planification | tous les jours à 7 h (Paris), après la sauvegarde de la nuit |
| Droits | la tâche dbt ne peut lire que le mot de passe de dbt ; la planification ne peut lancer que dbt |
| Échec d'un test | la tâche s'arrête avec le code 1, les tables finales restent intactes |
| Logs | CloudWatch, groupe `/greencoop/dbt`, conservés 30 jours |

### Vérifications après la création (23/12/2026)

| Contrôle | Résultat |
|---|---|
| Image envoyée dans le dépôt privé | oui, 165 Mo |
| Création des comptes et du schéma `raw` dans RDS | code de sortie 0, en 64 s |
| Connexion de dbt à RDS, chiffrée, avec le compte `dbt_transformer` | réussie, code de sortie 0 |
| `dbt build` avant le premier chargement (base vide) | **échec attendu**, code de sortie 1, e-mail d'alerte envoyé |
| `dbt build` après le chargement | **113 réussites, 1 avertissement connu, 0 erreur**, comme en local ; 14 s. Le 29/12, avec les nouveaux tests : 119 réussites, 15 s |
| Lancement automatique, par une copie ponctuelle de la planification (mêmes droits, même cible) | dbt lancé par AWS sans intervention, code de sortie 0, 113 réussites |
| Planification quotidienne | activée |
| Failles connues dans l'image (analyse ECR) | 2 critiques et 6 élevées |

Les failles concernent des outils Linux de l'image (`perl`, `util-linux`, `cyrus-sasl2`), pas dbt.
Debian n'avait pas publié de correction à cette date. Le risque est faible : le conteneur n'accepte
aucune connexion entrante, n'a pas de droits administrateur et n'exécute que notre code. Il faut
reconstruire l'image quand les corrections sortent.

## 7. Airbyte sur EC2

Décrit dans `infra/aws/03-airbyte.yml`. Même version qu'en local (abctl 0.30.4, Airbyte 2.6.0).

```powershell
.\infra\aws\deploy.ps1 airbyte                # crée la machine et installe Airbyte
.\infra\aws\airbyte.ps1 allumer               # démarre la machine
.\infra\aws\airbyte.ps1 ouvrir                # tunnel : Airbyte est sur http://localhost:8001
.\infra\aws\airbyte.ps1 copier-mdp-airbyte    # mot de passe dans le presse-papiers
.\infra\aws\airbyte.ps1 coller-secrets        # guide pour coller les clés dans les formulaires
.\infra\aws\airbyte.ps1 eteindre              # arrête la machine, sans rien effacer
```

| Sujet | Choix |
|---|---|
| Machine | `m7i-flex.large`, 2 processeurs et 8 Go : la plus grande autorisée par le Free plan |
| Accès | **aucun port ouvert** ; l'interface passe par un tunnel chiffré avec la connexion AWS |
| Disque | 40 Go, chiffré |
| Droits | la machine peut seulement envoyer ses logs et recevoir le tunnel |
| Base | connexion chiffrée (`require`), compte `airbyte_loader`, schéma `raw` |
| Coût | extinction automatique à 23 h |

Réglages des sources et des connexions : [airbyte_configuration.md](airbyte_configuration.md).

**Pourquoi pas ECS ?** Airbyte ne s'installe plus qu'avec Kubernetes (abctl ou Helm). Une machine EC2 est
la solution la plus simple et la moins chère ici ; un vrai cluster (EKS) coûte environ 73 $ par mois
avant même la première machine.

### Vérifications (23/12/2026)

| Contrôle | Résultat |
|---|---|
| Test de connexion à RDS et aux deux sources S3 | réussi |
| Chargement InfoClimat | 1 enregistrement (le fichier entier), comme en local |
| Chargement Weather Underground | **3 807 lignes**, comme en local |
| Redémarrage de la machine | Airbyte revient seul en 2 à 3 minutes, connexions et historique intacts |
| Nouveaux chargements après le redémarrage et un passage de dbt, les deux en même temps | réussis en 1 min 15, au moins 2,3 Go de mémoire libre |

## 8. Surveillance

Décrite dans `infra/aws/04-surveillance.yml`. Tableau de bord CloudWatch : `greencoop`.

```powershell
.\infra\aws\deploy.ps1 surveillance -Email <adresse>   # création
.\infra\aws\deploy.ps1 surveillance                    # mise à jour, l'adresse est conservée
```

**Deux questions différentes, deux alarmes.** Un `dbt build` réussi prouve que le traitement marche, pas
que les données sont récentes : dbt peut réussir chaque matin en retraitant les mêmes données.

| Question | Mesure | Alarme |
|---|---|---|
| dbt a-t-il **tourné** ? | nombre de `dbt build` réussis | `greencoop-dbt-sans-reussite` |
| Les sources ont-elles été **rechargées** ? | heures depuis le dernier chargement Airbyte, par source | `greencoop-chargement-trop-ancien` |

L'âge est écrit par dbt à la fin de chaque build (`dbt/macros/journal_fraicheur.sql`), puis lu par
CloudWatch : `FRAICHEUR infoclimat 146.1 h, dernier releve 2024-10-07 12:00`.

| Alerte par e-mail | Déclenchée quand |
|---|---|
| `greencoop-tache-en-echec` | une tâche dbt échoue, test bloquant compris, ou ne démarre pas |
| `greencoop-dbt-sans-reussite` | aucun `dbt build` réussi depuis 26 heures |
| `greencoop-chargement-trop-ancien` | une source n'a pas été rechargée par Airbyte depuis 7 jours. Limite réglable (`AgeMaxChargementHeures`) : à ramener à 26 heures quand Airbyte sera lancé tous les matins |
| `greencoop-base-indisponible` | la base n'envoie plus de mesures depuis 15 minutes |
| `greencoop-base-processeur` | processeur de la base au-dessus de 80 % pendant 15 minutes |
| `greencoop-base-disque` | moins de 4 Go libres sur 20 |
| `greencoop-airbyte-en-panne` | la machine d'Airbyte ne répond plus aux contrôles d'AWS |
| `greencoop-airbyte-memoire` | mémoire de la machine au-dessus de 92 % pendant 15 minutes |
| `greencoop-sauvegarde-en-echec` | une sauvegarde échoue |

| Logs dans CloudWatch | Contenu | Durée |
|---|---|---|
| `/greencoop/dbt` | chaque lancement de dbt, test par test | 30 jours |
| `/greencoop/airbyte/synchronisations` | chaque chargement : lignes lues, lignes écrites, erreurs | 30 jours |
| `/greencoop/airbyte/application` et `/installation` | fonctionnement et installation d'Airbyte | 30 jours |

Les mots de passe et les clés du projet ont été cherchés dans les logs de dbt et des chargements : aucun
n'y apparaît.

**Limites** :

- Un chargement Airbyte en échec n'est pas signalé tout de suite, seulement quand les données dépassent
  l'âge limite. Il est lancé à la main, donc le résultat se voit à l'écran.
- Recharger le même fichier remet l'âge à zéro, même si son contenu n'a pas changé. C'est pourquoi la
  date du dernier relevé est écrite à côté : ici le 07/10/2024, car les fichiers livrés sont figés.
- Un `dbt test` réussi compte aussi comme une réussite de dbt dans `greencoop-dbt-sans-reussite`.

## 9. Sauvegardes et restauration

| Sauvegarde | Fréquence | Durée | Sert à |
|---|---|---|---|
| RDS | chaque nuit, plus les journaux en continu | 1 jour (maximum du Free plan) | revenir à un instant précis de la veille |
| AWS Backup | tous les jours, 9 h l'hiver (8 h UTC) | 14 jours | revenir plusieurs jours en arrière |

### Test de restauration (23/12/2026)

Une sauvegarde n'a de valeur que si on sait la restaurer. Test fait dans une base temporaire et privée,
sans toucher à la vraie, puis supprimée :

| Contrôle sur la base restaurée | Résultat |
|---|---|
| Durée de la sauvegarde | 4 min |
| Durée de la restauration | connexion possible après 4 min, tâche terminée après 16 min |
| Relevés retrouvés | **4 950 sur 4 950**, mêmes moyennes de température |
| Tests dbt | **101 réussis, 1 avertissement connu, 0 erreur** |
| Droits des comptes | conservés : l'écriture reste refusée à `ds_reader` |

```powershell
.\infra\aws\deploy.ps1 verifier -Hote <adresse de la base restaurée>
.\infra\aws\deploy.ps1 lancer-dbt -Commande test -Hote <adresse de la base restaurée>
```

## 10. Disponibilité et performance

```powershell
.\infra\aws\deploy.ps1 verifier
```

Mesures dans RDS, avec le compte en lecture seule des Data Scientists. Les temps des requêtes, refaits le
29/12/2026, sont ceux d'`EXPLAIN ANALYZE` (`Execution Time`, sans le trajet sur le réseau, une mesure par
requête). Les premiers temps publiés étaient faux : ils comptaient les lignes d'une sous-requête, et
PostgreSQL ne calculait pas les moyennes.

| Contrôle | Résultat |
|---|---|
| Relevés dans la table de faits | **4 950**, comme en local (1 143 InfoClimat et 3 807 Weather Underground) |
| Moyennes par heure d'une station, pour une journée | 0,3 ms |
| Moyennes par station et par jour, sur toute la table | 2,8 ms |
| Moyennes par station et par jour de la semaine, schéma en étoile complet | 5,7 ms |
| Suppression avec ce compte | refusée. Le test est toujours annulé (`ROLLBACK`) : avec des droits mal réglés, il le signale sans rien effacer |
| Du chargement à la mise à disposition | 2 min 40 au plus, `dbt build` compris |

En régime normal, les données sont disponibles après le lancement de dbt de 7 h. Pour les avoir tout de
suite après un chargement : `.\infra\aws\deploy.ps1 lancer-dbt`.

## 11. Utilisation courante

1. `aws login --profile greencoop`
2. `airbyte.ps1 allumer`, puis `airbyte.ps1 ouvrir`
3. Dans Airbyte, **Sync now** sur les deux connexions
4. `deploy.ps1 lancer-dbt`, ou attendre 7 h le lendemain
5. `airbyte.ps1 eteindre`

Avant l'étape 3, si de nouveaux fichiers sont livrés : mettre à jour les périodes attendues (`vars` de
`dbt/dbt_project.yml`), puis renvoyer l'image avec `deploy.ps1 image`.

## 12. Tout supprimer après la soutenance

À faire dans cet ordre, car les premières piles utilisent les suivantes :

1. Dans AWS Backup, supprimer les points de restauration du coffre `greencoop` : un coffre non vide
   bloque la suppression.
2. Supprimer les piles : `greencoop-surveillance`, `greencoop-airbyte`, `greencoop-dbt`, puis
   `greencoop-base`.
3. Supprimer la dernière copie de la base, que RDS garde par sécurité.
4. Vider et supprimer le bucket S3, supprimer la clé d'accès `airbyte-s3-reader`, le budget et le groupe
   de logs de RDS (`/aws/rds/instance/greencoop-db/postgresql`).
5. Vérifier dans **Billing** que plus rien n'est consommé.

```powershell
aws cloudformation delete-stack --stack-name greencoop-surveillance --profile greencoop
```

## 13. Captures pour la soutenance

À ranger dans `docs/captures/`, un dossier **exclu de git** : le dépôt est public, et une capture de
la console AWS peut montrer le numéro de compte. Ne jamais capturer un mot de passe affiché.

| # | Capture | Fait |
|---|---|---|
| 1 | Crédits restants (`01a`) et budget (`01b`) | ☑ |
| 2 | `dbt build` dans le conteneur, en local (`02`) | ☑ |
| 3 | Pile CloudFormation : création en cours (`03a`), terminée (`03b`) | ☑ |
| 4 | RDS : configuration et chiffrement (`04a`), pare-feu (`04b`), sauvegardes (`04c`) | ☑ |
| 5 | Secrets Manager : liste des secrets, **sans afficher les valeurs** (`05`) | ☑ |
| 6 | Airbyte sur EC2 : chargements réussis d'InfoClimat (`06a`) et de Weather Underground (`06b`) | ☑ |
| 7 | ECS : planification (`07a`), création des comptes (`07b`), dépôt d'images (`07c`), tâche dbt terminée (`07d`), tâche lancée automatiquement (`07e`) | ☑ |
| 8 | CloudWatch : logs de la création des comptes (`08a`), de dbt (`08b`), des chargements Airbyte (`08c`) | ☑ |
| 9 | CloudWatch : tableau de bord (`09a`) et alarmes (`09b`) | ☑ |
| 10 | E-mail d'alerte reçu (`10`) | ☑ |
| 11 | Restauration : les deux bases dans RDS (`11a`), tâche terminée dans AWS Backup (`11b`) | ☑ |
| 12 | Suppression des ressources après la soutenance | ☐ |
| 13 | CloudWatch après la revue : 7 alarmes, réussites de dbt et âge du chargement (`15`) | ☑ |
