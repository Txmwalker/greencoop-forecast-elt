<#
.SYNOPSIS
  Supprime les sockets Unix périmés qui empêchent Docker Desktop de démarrer.
.DESCRIPTION
  Après un arrêt brutal, Docker Desktop laisse des fichiers socket (AF_UNIX) que
  Windows ne sait plus supprimer. Au démarrage suivant, Docker plante avec :
    "remove ...\dockerInference: The file cannot be accessed by the system"
  WSL, lui, sait les supprimer. À lancer quand Docker Desktop est fermé.
#>
$ErrorActionPreference = 'Stop'
if (Get-Process -Name 'Docker Desktop', 'com.docker.backend' -ErrorAction SilentlyContinue) {
    throw "Quitte d'abord complètement Docker Desktop, puis relance ce script."
}

$folders = @(
    "$env:LOCALAPPDATA\Docker\run",
    "$env:LOCALAPPDATA\docker-secrets-engine"
)
$sockets = foreach ($f in $folders) {
    if (Test-Path -LiteralPath $f) {
        Get-ChildItem -LiteralPath $f -Force -File -Attributes ReparsePoint
    }
}
if (-not $sockets) {
    Write-Output "Aucun socket périmé trouvé."
    return
}

foreach ($s in $sockets) {
    $linuxPath = (wsl -- wslpath -a ($s.FullName -replace '\\', '/')).Trim()
    wsl -- rm -f $linuxPath
    if (Test-Path -LiteralPath $s.FullName) {
        Write-Output "ÉCHEC   : $($s.FullName)"
    }
    else {
        Write-Output "Supprimé : $($s.FullName)"
    }
}
wsl --shutdown
Write-Output "Terminé. Tu peux relancer Docker Desktop."
