#!/bin/bash
# Exécuté une seule fois par l'image postgres, à la création du volume de données.
# Crée les rôles applicatifs selon le principe du moindre privilège :
#   - airbyte_loader  : charge les données brutes (schéma raw + airbyte_internal)
#   - dbt_transformer : lit les données brutes, crée ses propres schémas (staging, marts...)
#   - ds_reader       : lecture seule sur ce que dbt publie (Data Scientists / SageMaker)
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v db="$POSTGRES_DB" \
  -v airbyte_user="$AIRBYTE_DB_USER" -v airbyte_pwd="$AIRBYTE_DB_PASSWORD" \
  -v dbt_user="$DBT_DB_USER" -v dbt_pwd="$DBT_DB_PASSWORD" \
  -v reader_user="$READER_DB_USER" -v reader_pwd="$READER_DB_PASSWORD" <<'EOSQL'
CREATE ROLE :"airbyte_user" LOGIN PASSWORD :'airbyte_pwd';
CREATE ROLE :"dbt_user"     LOGIN PASSWORD :'dbt_pwd';
CREATE ROLE :"reader_user"  LOGIN PASSWORD :'reader_pwd';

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
