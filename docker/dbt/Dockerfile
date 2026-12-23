# Image dbt du projet : la même en local (docker compose run --rm dbt) et sur AWS (tâche ECS).
# Aucun secret dans l'image : la connexion à la base vient de variables d'environnement.
FROM python:3.12-slim

# psql sert uniquement à initialiser la base (docker/postgres/init/01-init.sh)
RUN apt-get update \
    && apt-get install -y --no-install-recommends postgresql-client \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --disable-pip-version-check -r requirements.txt

# Certificats d'autorité d'Amazon RDS : permettent de vérifier l'identité de la base (verify-full)
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /etc/ssl/rds-ca.pem

COPY docker/postgres/init/01-init.sh /app/init/01-init.sh
COPY dbt/ /app/dbt/

WORKDIR /app/dbt
# Le conteneur n'écrit que dans /tmp. Les logs sortent dans la console, donc dans CloudWatch sur AWS.
ENV DBT_PROFILES_DIR=/app/dbt \
    DBT_TARGET_PATH=/tmp/target \
    DBT_LOG_PATH=/tmp/logs \
    DBT_USE_COLORS=false \
    DBT_SEND_ANONYMOUS_USAGE_STATS=false \
    PYTHONUNBUFFERED=1

# Paquets dbt (dbt_utils) installés dans l'image : rien à télécharger à chaque exécution
RUN dbt deps && rm -rf /tmp/target /tmp/logs

# Pas de droits administrateur dans le conteneur
RUN useradd --create-home dbt
USER dbt

ENTRYPOINT ["dbt"]
# build, et non run : les tests protègent les tables finales
CMD ["build"]
