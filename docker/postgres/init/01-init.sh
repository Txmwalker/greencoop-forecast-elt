#!/bin/bash
# Crée les rôles applicatifs selon le principe du moindre privilège :
#   - airbyte_loader  : charge les données brutes (schéma raw + airbyte_internal)
#   - dbt_transformer : lit les données brutes, crée ses propres schémas (staging, marts...)
#   - ds_reader       : lecture seule sur ce que dbt publie (Data Scientists / SageMaker)
#
# En local : exécuté une seule fois par l'image postgres, à la création du volume de données.
# Sur AWS  : exécuté par une tâche ECS ponctuelle, face à RDS. L'adresse de la base et le mot de
#            passe administrateur viennent alors des variables PGHOST et PGPASSWORD.
#
# Peut être relancé sans risque : un rôle existant est conservé, son mot de passe est mis à jour.
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v db="$POSTGRES_DB" \
  -v airbyte_user="$AIRBYTE_DB_USER" -v airbyte_pwd="$AIRBYTE_DB_PASSWORD" \
  -v dbt_user="$DBT_DB_USER" -v dbt_pwd="$DBT_DB_PASSWORD" \
  -v reader_user="$READER_DB_USER" -v reader_pwd="$READER_DB_PASSWORD" <<'EOSQL'
SELECT format('CREATE ROLE %I LOGIN', nom)
FROM (VALUES (:'airbyte_user'), (:'dbt_user'), (:'reader_user')) AS roles (nom)
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = nom) \gexec

ALTER ROLE :"airbyte_user" PASSWORD :'airbyte_pwd';
ALTER ROLE :"dbt_user"     PASSWORD :'dbt_pwd';
ALTER ROLE :"reader_user"  PASSWORD :'reader_pwd';

-- Sur RDS, l'administrateur n'est pas superutilisateur : il doit être membre d'un rôle pour lui
-- attribuer un schéma ou définir ses droits par défaut.
GRANT :"airbyte_user", :"dbt_user" TO CURRENT_USER;

GRANT CONNECT ON DATABASE :"db" TO :"airbyte_user", :"dbt_user", :"reader_user";

-- Airbyte : propriétaire du schéma raw, peut créer airbyte_internal
GRANT CREATE ON DATABASE :"db" TO :"airbyte_user";
CREATE SCHEMA IF NOT EXISTS raw AUTHORIZATION :"airbyte_user";

-- dbt : lit tout ce qu'Airbyte charge, crée ses propres schémas
GRANT CREATE ON DATABASE :"db" TO :"dbt_user";
GRANT USAGE ON SCHEMA raw TO :"dbt_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"airbyte_user" GRANT USAGE ON SCHEMAS TO :"dbt_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"airbyte_user" GRANT SELECT ON TABLES TO :"dbt_user";

-- Data Scientists : lecture seule sur les objets créés par dbt
ALTER DEFAULT PRIVILEGES FOR ROLE :"dbt_user" GRANT USAGE ON SCHEMAS TO :"reader_user";
ALTER DEFAULT PRIVILEGES FOR ROLE :"dbt_user" GRANT SELECT ON TABLES TO :"reader_user";
EOSQL
echo "Initialisation terminée : rôles, schéma raw et droits par défaut en place."
