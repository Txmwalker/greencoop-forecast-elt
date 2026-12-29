# Déploie une partie de l'infrastructure AWS décrite dans ce dossier.
#
#   .\infra\aws\deploy.ps1 budget -Email <adresse>   alerte sur la consommation des crédits
#   .\infra\aws\deploy.ps1 base                      base RDS, pare-feu, mots de passe, sauvegardes
#   .\infra\aws\deploy.ps1 dbt                       dépôt d'images, tâches ECS, planification
#   .\infra\aws\deploy.ps1 dbt -Planification ENABLED   active le lancement quotidien
#   .\infra\aws\deploy.ps1 image                     construit l'image dbt et l'envoie sur AWS
#   .\infra\aws\deploy.ps1 lancer-init               crée les comptes de la base (une fois)
#   .\infra\aws\deploy.ps1 lancer-dbt                lance dbt build tout de suite
#   .\infra\aws\deploy.ps1 lancer-dbt -Commande debug   vérifie seulement la connexion à la base
#   .\infra\aws\deploy.ps1 verifier                  lignes, délai et temps de réponse, avec le compte ds_reader
#   .\infra\aws\deploy.ps1 airbyte                   machine EC2 d'Airbyte (ensuite : airbyte.ps1)
#   .\infra\aws\deploy.ps1 surveillance -Email <adresse>   alarmes, tableau de bord, sauvegardes longues
#                                                         (-Email : à la création seulement)
#
# Avant : aws login --profile greencoop
param(
    [Parameter(Mandatory)]
    [ValidateSet('budget', 'base', 'dbt', 'image', 'lancer-init', 'lancer-dbt', 'verifier', 'airbyte', 'surveillance')]
    [string]$Partie,
    [string]$Email,
    [int]$BackupRetentionDays = 1,
    # Sans cette option, le réglage en place est conservé (désactivé à la création)
    [ValidateSet('ENABLED', 'DISABLED')][string]$Planification,
    [ValidateSet('build', 'debug', 'test')][string]$Commande = 'build',
    # Adresse d'une autre base à contrôler, par exemple une sauvegarde restaurée
    [string]$Hote
)
$ErrorActionPreference = 'Stop'
$env:AWS_PROFILE = 'greencoop'
$env:AWS_PAGER = ''
$env:AWS_CLI_FILE_ENCODING = 'UTF-8'
$env:AWS_CLI_OUTPUT_ENCODING = 'UTF-8'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$aws = "$env:ProgramFiles\Amazon\AWSCLIV2\aws.exe"
$tag = 'Projet=greencoop-forecast'

# Mettre entre guillemets tout paramètre contenant une virgule : PowerShell le couperait en deux.
function Invoke-Aws {
    $sortie = & $aws @args
    if ($LASTEXITCODE -ne 0) { throw "Commande AWS en échec : aws $($args[0]) $($args[1])" }
    $sortie
}

function Get-Reseau {
    $vpc = Invoke-Aws ec2 describe-vpcs --filters "Name=is-default,Values=true" --query 'Vpcs[0].VpcId' --output text
    $subnets = (Invoke-Aws ec2 describe-subnets --filters "Name=vpc-id,Values=$vpc" --query 'Subnets[].SubnetId' --output text) -split '\s+' -join ','
    @{ Vpc = $vpc; Subnets = $subnets }
}

# Lance une tâche ECS, attend la fin, affiche ses logs et son code de sortie (0 = réussite)
function Start-Tache([string]$Famille, [string]$Conteneur, [string]$Prefixe, [string[]]$Ordre, [int]$Lignes = 25) {
    $subnets = (Get-Reseau).Subnets
    $sg = Invoke-Aws cloudformation list-exports --query "Exports[?Name=='greencoop-dbt-sg'].Value" --output text
    # Remplace la commande par défaut du conteneur et l'adresse de la base, si demandé
    $conteneurModifie = @{ name = $Conteneur }
    if ($Ordre) { $conteneurModifie.command = $Ordre }
    if ($Hote) { $conteneurModifie.environment = @('POSTGRES_HOST', 'PGHOST' | ForEach-Object { @{ name = $_; value = $Hote } }) }
    $fichier = New-TemporaryFile
    try {
        [IO.File]::WriteAllText($fichier.FullName, (@{ containerOverrides = @($conteneurModifie) } | ConvertTo-Json -Depth 5))
        $arn = Invoke-Aws ecs run-task --cluster greencoop --task-definition $Famille --launch-type FARGATE `
            --network-configuration "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$sg],assignPublicIp=ENABLED}" `
            --overrides "file://$($fichier.FullName)" --query 'tasks[0].taskArn' --output text
    }
    finally { Remove-Item $fichier.FullName }
    $id = ($arn -split '/')[-1]
    "Tâche $Famille lancée ($id), attente de la fin..."
    Invoke-Aws ecs wait tasks-stopped --cluster greencoop --tasks $id
    $fin = Invoke-Aws ecs describe-tasks --cluster greencoop --tasks $id --output json | Out-String | ConvertFrom-Json
    $code = $fin.tasks[0].containers[0].exitCode
    if ($null -eq $code) { throw "La tâche n'a pas démarré : $($fin.tasks[0].stoppedReason)" }
    Invoke-Aws logs get-log-events --log-group-name /greencoop/dbt --log-stream-name "$Prefixe/$Conteneur/$id" `
        --limit $Lignes --query 'events[].message' --output json | Out-String | ConvertFrom-Json | ForEach-Object { $_ }
    "Code de sortie : $code"
    if ($code -ne 0) { exit $code }
}

switch ($Partie) {
    'budget' {
        if (-not $Email) { throw "Indique l'adresse qui recevra les alertes : -Email <adresse>" }
        # Montant mensuel compté avant déduction des crédits : c'est leur consommation qui est suivie.
        $budget = @{
            BudgetName = 'greencoop-credits'; BudgetType = 'COST'; TimeUnit = 'MONTHLY'
            BudgetLimit = @{ Amount = '30'; Unit = 'USD' }
            CostTypes = @{ IncludeCredit = $false; IncludeRefund = $false }
        }
        $alertes = @(50, 80, 100 | ForEach-Object {
            @{
                Notification = @{ NotificationType = 'ACTUAL'; ComparisonOperator = 'GREATER_THAN'; Threshold = $_; ThresholdType = 'PERCENTAGE' }
                Subscribers = @(@{ SubscriptionType = 'EMAIL'; Address = $Email })
            }
        })
        # Fichier temporaire : l'adresse n'est jamais écrite dans le projet
        $demande = New-TemporaryFile
        try {
            $compte = Invoke-Aws sts get-caller-identity --query Account --output text
            $json = @{ AccountId = $compte; Budget = $budget; NotificationsWithSubscribers = $alertes } | ConvertTo-Json -Depth 6
            [IO.File]::WriteAllText($demande.FullName, $json)
            Invoke-Aws budgets create-budget --region us-east-1 --cli-input-json "file://$($demande.FullName)"
            "Budget créé : alertes à 15, 24 et 30 `$ par mois. Confirme l'adresse depuis l'e-mail envoyé par AWS."
        }
        finally { Remove-Item $demande.FullName }
    }
    'base' {
        $reseau = Get-Reseau
        Invoke-Aws cloudformation deploy --stack-name greencoop-base --template-file "$PSScriptRoot\01-base.yml" `
            --parameter-overrides "VpcId=$($reseau.Vpc)" "SubnetIds=$($reseau.Subnets)" "BackupRetentionDays=$BackupRetentionDays" `
            --tags $tag --no-fail-on-empty-changeset
    }
    'dbt' {
        $parametres = @("SubnetIds=$((Get-Reseau).Subnets)")
        if ($Planification) { $parametres += "ScheduleState=$Planification" }
        Invoke-Aws cloudformation deploy --stack-name greencoop-dbt --template-file "$PSScriptRoot\02-dbt.yml" `
            --parameter-overrides @parametres --capabilities CAPABILITY_IAM --tags $tag --no-fail-on-empty-changeset
    }
    'airbyte' {
        # Même zone que la base : pas de frais de transfert entre zones
        $zone = Invoke-Aws rds describe-db-instances --db-instance-identifier greencoop-db --query 'DBInstances[0].AvailabilityZone' --output text
        $parametres = @("SubnetId=$(Invoke-Aws ec2 describe-subnets --filters "Name=default-for-az,Values=true" "Name=availability-zone,Values=$zone" --query 'Subnets[0].SubnetId' --output text)")
        # Image choisie à la création seulement : en changer effacerait Airbyte
        $existe = Invoke-Aws cloudformation list-exports --query "Exports[?Name=='greencoop-airbyte-instance'].Value" --output text
        if (-not $existe) {
            $parametres += "ImageId=$(Invoke-Aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)"
        }
        Invoke-Aws cloudformation deploy --stack-name greencoop-airbyte --template-file "$PSScriptRoot\03-airbyte.yml" `
            --parameter-overrides @parametres --capabilities CAPABILITY_IAM --tags $tag --no-fail-on-empty-changeset
    }
    'surveillance' {
        # Mise à jour : sans -Email, l'adresse déjà enregistrée est conservée
        $existe = Invoke-Aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE UPDATE_ROLLBACK_COMPLETE `
            --query "StackSummaries[?StackName=='greencoop-surveillance'].StackName" --output text
        if (-not $Email -and -not $existe) { throw "Indique l'adresse qui recevra les alertes : -Email <adresse>" }
        $parametres = @(if ($Email) { '--parameter-overrides', "Email=$Email" })
        Invoke-Aws cloudformation deploy --stack-name greencoop-surveillance --template-file "$PSScriptRoot\04-surveillance.yml" `
            @parametres --capabilities CAPABILITY_IAM --tags $tag --no-fail-on-empty-changeset
    }
    'image' {
        $depot = Invoke-Aws ecr describe-repositories --repository-names greencoop-dbt --query 'repositories[0].repositoryUri' --output text
        docker build -f "$PSScriptRoot\..\..\docker\dbt\Dockerfile" -t greencoop-dbt -t "${depot}:latest" "$PSScriptRoot\..\.."
        if ($LASTEXITCODE -ne 0) { throw 'Construction de l''image en échec' }
        # Mot de passe temporaire (12 h), trop long pour le coffre-fort de Windows qu'utilise
        # « docker login » : il passe par un fichier temporaire, supprimé juste après l'envoi.
        $hote = docker context inspect --format '{{.Endpoints.docker.Host}}'
        $config = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
        New-Item -ItemType Directory $config | Out-Null
        try {
            $jeton = Invoke-Aws ecr get-authorization-token --query 'authorizationData[0].authorizationToken' --output text
            $json = @{ auths = @{ ($depot -split '/')[0] = @{ auth = $jeton } } } | ConvertTo-Json -Depth 3
            [IO.File]::WriteAllText("$config\config.json", $json)
            docker --config $config --host $hote push "${depot}:latest"
            if ($LASTEXITCODE -ne 0) { throw 'Envoi de l''image en échec' }
        }
        finally { Remove-Item -Recurse -Force $config }
    }
    'lancer-init' { Start-Tache -Famille greencoop-init -Conteneur init -Prefixe init }
    'lancer-dbt' { Start-Tache -Famille greencoop-dbt -Conteneur dbt -Prefixe build -Ordre @{ build = @('build'); debug = @('debug', '--connection'); test = @('test') }[$Commande] }
    'verifier' {
        $sql = [IO.File]::ReadAllText("$PSScriptRoot\verifier.sql").Replace("`r`n", "`n")
        $ordre = 'export PGUSER=$READER_DB_USER PGPASSWORD=$READER_DB_PASSWORD PGDATABASE=$POSTGRES_DB; psql -X -v ON_ERROR_STOP=1 <<''FIN'' 2>&1' + "`n$sql`nFIN"
        Start-Tache -Famille greencoop-init -Conteneur init -Prefixe init -Ordre '-c', $ordre -Lignes 200
    }
}
