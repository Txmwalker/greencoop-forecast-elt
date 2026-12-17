# Configuration AWS – Forecast 2.0

Stockage des fichiers sources sur Amazon S3, et accès en lecture seule pour Airbyte.
Aucun secret dans ce document : les clés d'accès restent hors du projet.

## 1. Compte AWS

| Élément | Valeur | Remarque |
|---|---|---|
| Type d'inscription | « nouvelle expérience AWS » (*Sign up for AWS (new)*) | pas d'utilisateur *root* : le compte appartient à un identifiant **AWS Builder ID** |
| Connexion | <https://settings.aws.com> ou <https://console.aws.amazon.com/>, puis « nouvelle expérience AWS » | avec l'e-mail et le mot de passe de l'inscription. Le formulaire « utilisateur IAM » ne sert pas ici |
| Plan | **Free plan** | aucune facturation possible tant qu'on ne passe pas au plan payant (action manuelle et définitive) |
| Durée du Free plan | 6 mois ou jusqu'à épuisement des crédits (100 $ + jusqu'à 100 $) | ensuite : compte suspendu, sans facturation, puis données effacées 90 jours plus tard |
| Région | **eu-north-1 (Stockholm)** | fixée automatiquement selon le pays, non modifiable. Les données restent dans l'Union européenne |
| Sécurité | MFA activée | |

À ne jamais faire pour rester gratuit : cliquer sur **Upgrade / Mettre à niveau**, ou activer les
**fonctionnalités avancées**. Le widget **Coût et utilisation** de la page d'accueil de la console
indique le plan et les crédits restants.

## 2. Bucket S3

| Paramètre | Valeur | Pourquoi |
|---|---|---|
| Nom | `greencoop-forecast-sources-<id-compte>-eu-north-1-an` | suffixe ajouté automatiquement par AWS |
| Type | Usage général (*General purpose*) | |
| Espace de noms | **régional du compte** (recommandé par AWS) | le nom est réservé à ce compte : personne d'autre ne pourra le recréer, même après suppression |
| Accès public | **tout bloqué** | seuls le propriétaire et l'utilisateur IAM d'Airbyte peuvent lire |
| Gestion des versions | **activée** | si un fichier est remplacé, l'ancienne version est conservée : aucune donnée source perdue |
| Chiffrement | SSE-S3, clé de compartiment activée (par défaut) | chiffrement au repos sans coût |
| Verrouillage d'objet | désactivé | |

### Organisation des fichiers

Les fichiers sources sont déposés **tels quels**, sans être renommés ni modifiés. Pour Weather
Underground, le dossier `par_feuille/` contient en plus un CSV par feuille Excel, produit par
`scripts/split_wunderground_excel.py` : c'est ce qu'Airbyte lit.

```
greencoop-forecast-sources-<id-compte>-eu-north-1-an/
├── infoclimat/
│   └── Data_Source1_011024-071024.json                 516 Ko
└── weather_underground/
    ├── Weather+Underground+-+Ichtegem,+BE.xlsx            134 Ko   original
    ├── Weather+Underground+-+La+Madeleine,+FR.xlsx        131 Ko   original
    └── par_feuille/
        ├── Weather+Underground+-+Ichtegem,+BE/
        │   └── 011024.csv … 071024.csv                     7 fichiers, un par feuille (jour)
        └── Weather+Underground+-+La+Madeleine,+FR/
            └── 011024.csv … 071024.csv                     7 fichiers
```

Copie locale de tous ces fichiers : dossier `sources/` du projet. Dépôt fait à la main dans la
console S3 (**Charger**, puis **Ajouter des fichiers** ou **Ajouter un dossier**).

| Fichier source | SHA-256 |
|---|---|
| `Data_Source1_011024-071024.json` (téléchargé depuis le S3 d'OpenClassrooms) | `3A3296400F32288F5CD333051104A43368530680858A6C983299554FB5CB7BD8` |
| `Weather+Underground+-+Ichtegem,+BE.xlsx` | `653D21D6EADF380119E24F7590F15F17953C9CA13FEEF73E787A7FDFDFB26E70` |
| `Weather+Underground+-+La+Madeleine,+FR.xlsx` | `E95EE347494B5234B2C93F9BD5DE76826F94B493A9C9DB8CFBBBE0FB98EABA8E` |

## 3. Accès d'Airbyte : utilisateur IAM en lecture seule

La version locale d'Airbyte ne gère pas les rôles IAM : elle a besoin d'une clé d'accès. On crée donc
un utilisateur technique, sans accès à la console, qui ne peut **que lire** ce bucket.

| Élément | Valeur |
|---|---|
| Utilisateur IAM | `airbyte-s3-reader` (pas d'accès console) |
| Politique | `lecture-bucket-sources`, politique **en ligne** (onglet Autorisations, flèche ▼ de « Ajouter des autorisations », puis « Créer une politique en ligne ») |
| Clé d'accès | cas d'usage « Application exécutée en dehors d'AWS » ; saisie directement dans Airbyte, fichier .csv conservé hors du projet |

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ListerLeBucket",
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::NOM-DU-BUCKET"
    },
    {
      "Sid": "LireLesFichiers",
      "Effect": "Allow",
      "Action": "s3:GetObject",
      "Resource": "arn:aws:s3:::NOM-DU-BUCKET/*"
    }
  ]
}
```

`s3:ListBucket` porte sur le bucket lui-même (lister son contenu), `s3:GetObject` sur les fichiers
qu'il contient (`/*`). Ce sont les deux seules permissions demandées par les connecteurs Airbyte.
Avec ces clés, on ne peut ni écrire, ni supprimer, ni créer de ressource payante.

## 4. Coûts

Volume stocké : moins de 1 Mo. Le stockage et les quelques lectures par Airbyte coûtent une fraction
de centime, déduite des crédits du Free plan.
