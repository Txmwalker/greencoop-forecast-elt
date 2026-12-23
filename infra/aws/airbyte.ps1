# Utilise l'Airbyte installé sur AWS. La machine n'est pas ouverte sur Internet : on y accède par un
# tunnel chiffré (Session Manager), avec sa connexion AWS.
#
#   .\infra\aws\airbyte.ps1 allumer          démarre la machine (environ 0,11 $ par heure)
#   .\infra\aws\airbyte.ps1 ouvrir           ouvre le tunnel : Airbyte est sur http://localhost:8001
#   .\infra\aws\airbyte.ps1 identifiants     affiche l'e-mail et le mot de passe d'Airbyte
#   .\infra\aws\airbyte.ps1 copier-mdp-airbyte   copie le mot de passe d'Airbyte, sans l'afficher
#   .\infra\aws\airbyte.ps1 copier-mdp-base  copie le mot de passe airbyte_loader, sans l'afficher
#   .\infra\aws\airbyte.ps1 coller-secrets   guide pas à pas pour coller les secrets dans Airbyte
#   .\infra\aws\airbyte.ps1 etat             allumée ou éteinte ?
#   .\infra\aws\airbyte.ps1 eteindre         arrête la machine, sans rien effacer
#
# Avant : aws login --profile greencoop
param(
    [Parameter(Mandatory)]
    [ValidateSet('allumer', 'ouvrir', 'identifiants', 'copier-mdp-airbyte', 'copier-mdp-base', 'coller-secrets', 'etat', 'eteindre')]
    [string]$Action,
    [string]$FichierCle = "$env:USERPROFILE\cles-aws\airbyte-s3-reader_accessKeys.csv"
)
$ErrorActionPreference = 'Stop'
$env:AWS_PROFILE = 'greencoop'
$env:AWS_PAGER = ''
$env:Path += ";$env:ProgramFiles\Amazon\AWSCLIV2;$env:ProgramFiles\Amazon\SessionManagerPlugin\bin"

$machine = aws cloudformation list-exports --query "Exports[?Name=='greencoop-airbyte-instance'].Value" --output text
if ($LASTEXITCODE -ne 0 -or -not $machine) { throw 'Machine introuvable : reconnecte-toi avec « aws login --profile greencoop ».' }

switch ($Action) {
    'allumer' {
        aws ec2 start-instances --instance-ids $machine --query 'StartingInstances[0].CurrentState.Name' --output text
        aws ec2 wait instance-status-ok --instance-ids $machine
        "Machine prête. Airbyte met encore quelques minutes à démarrer."
    }
    'ouvrir' {
        "Airbyte : http://localhost:8001 (garder cette fenêtre ouverte, Ctrl+C pour fermer)"
        aws ssm start-session --target $machine --document-name AWS-StartPortForwardingSession `
            --parameters "portNumber=8000,localPortNumber=8001"
    }
    'identifiants' {
        aws ssm start-session --target $machine --document-name AWS-StartInteractiveCommand `
            --parameters "command=sudo HOME=/root /usr/local/bin/abctl local credentials"
    }
    'copier-mdp-airbyte' {
        $sortie = aws ssm start-session --target $machine --document-name AWS-StartInteractiveCommand `
            --parameters "command=sudo HOME=/root /usr/local/bin/abctl local credentials" | Out-String
        # Retire les codes de couleur du terminal avant de chercher la ligne « Password »
        $texte = $sortie -replace "$([char]27)\[[0-9;?]*[A-Za-z]", ''
        if ($texte -notmatch '(?m)^\s*Password:\s*(\S+)') { throw 'Mot de passe introuvable : Airbyte est-il allumé ?' }
        Set-Clipboard $Matches[1]
        "Mot de passe d'Airbyte copié ($($Matches[1].Length) caractères) : colle-le avec Ctrl+V."
    }
    'copier-mdp-base' {
        $secret = aws secretsmanager get-secret-value --secret-id greencoop/airbyte_loader --query SecretString --output text
        if ($LASTEXITCODE -ne 0) { throw 'Lecture du mot de passe refusée.' }
        ($secret | ConvertFrom-Json).password | Set-Clipboard
        "Mot de passe copié : colle-le dans Airbyte avec Ctrl+V."
    }
    'coller-secrets' {
        # Copie les trois secrets l'un après l'autre, sans les afficher, puis vide le presse-papiers
        $cle = (Get-Content $FichierCle)[1] -split ',' | ForEach-Object { $_.Trim().Trim('"') }
        $base = aws secretsmanager get-secret-value --secret-id greencoop/airbyte_loader --query SecretString --output text
        if ($LASTEXITCODE -ne 0) { throw 'Lecture du mot de passe refusée.' }
        try {
            Set-Clipboard ($base | ConvertFrom-Json).password
            Read-Host "`n1/3 COPIÉ : mot de passe de la base`n    -> onglet Destination, case « Password » : Ctrl+V`n    Reviens ici et appuie sur Entrée" | Out-Null
            Set-Clipboard $cle[0]
            Read-Host "`n2/3 COPIÉ : identifiant de la clé S3`n    -> les DEUX onglets Source, case « AWS Access Key ID » : Ctrl+V`n    Reviens ici et appuie sur Entrée" | Out-Null
            Set-Clipboard $cle[1]
            Read-Host "`n3/3 COPIÉ : secret de la clé S3`n    -> les DEUX onglets Source, case « AWS Secret Access Key » : Ctrl+V`n    Reviens ici et appuie sur Entrée" | Out-Null
        }
        finally { Set-Clipboard ' ' }
        "`nTerminé : les secrets ne sont plus dans le presse-papiers."
    }
    'etat' { aws ec2 describe-instances --instance-ids $machine --query 'Reservations[0].Instances[0].State.Name' --output text }
    'eteindre' { aws ec2 stop-instances --instance-ids $machine --query 'StoppingInstances[0].CurrentState.Name' --output text }
}
