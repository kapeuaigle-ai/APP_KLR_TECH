# Fabrique l'archive PORTABLE d'iGesPro.
#
#   powershell -ExecutionPolicy Bypass -File installer\build_portable.ps1
#
# Version d'essai : un dossier à décompresser et un .exe à double-cliquer,
# sans installation ni raccourci. Sert à faire valider l'application avant de
# produire le vrai installateur (`build_installer.ps1`).
#
# Le ZIP porte le même contenu que l'installateur — même build release, mêmes
# DLL, même dossier `data` — plus un LISEZ-MOI. Ce qui est validé ici est donc
# exactement ce qui sera installé ensuite.

param(
    # Saute la reconstruction Flutter. À n'utiliser que si le build release
    # vient d'être fait à la main dans la même session.
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot

# Version : lue dans pubspec.yaml, vérifiée contre la copie du code — même
# contrôle que `build_installer.ps1`, pour que le nom de l'archive ne puisse
# pas annoncer autre chose que ce que l'application affiche.
$pubspec = Get-Content (Join-Path $racine 'pubspec.yaml') -Raw
if ($pubspec -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)') {
    throw "Version introuvable dans pubspec.yaml"
}
$version = $Matches[1]

$versionDart = Get-Content (Join-Path $racine 'lib\core\version.dart') -Raw
if ($versionDart -notmatch "kAppVersion\s*=\s*'([^']+)'") {
    throw "kAppVersion introuvable dans lib/core/version.dart"
}
if ($Matches[1] -ne $version) {
    throw "Versions divergentes : pubspec.yaml dit $version, lib/core/version.dart dit $($Matches[1]). Alignez-les."
}
Write-Host "==> Version $version" -ForegroundColor Cyan

if (-not $SkipBuild) {
    Write-Host '==> Compilation release de l''application' -ForegroundColor Cyan
    Push-Location $racine
    try {
        & flutter build windows --release
        if ($LASTEXITCODE -ne 0) { throw "flutter build a échoué (code $LASTEXITCODE)" }
    } finally {
        Pop-Location
    }
}

$release = Join-Path $racine 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'iGesPro.exe'))) {
    throw "Build release introuvable dans $release"
}

$sortie = Join-Path $PSScriptRoot 'output'
New-Item -ItemType Directory -Force $sortie | Out-Null

# Dossier intermédiaire portant le nom que verra le manager une fois l'archive
# décompressée — et non « Release », qui ne lui dirait rien.
$nom = "iGesPro-$version-portable"
$staging = Join-Path $sortie $nom
if (Test-Path $staging) { Remove-Item $staging -Recurse -Force }
New-Item -ItemType Directory -Force $staging | Out-Null

Write-Host '==> Copie des fichiers' -ForegroundColor Cyan
Copy-Item (Join-Path $release '*') $staging -Recurse -Force
# Exe d'avant le renommage, que `flutter build` laisse dans Release : il
# lancerait l'ancienne version, sur l'ancien dossier de données.
Remove-Item (Join-Path $staging 'klr_tech_app.exe') -ErrorAction SilentlyContinue
Copy-Item (Join-Path $PSScriptRoot 'LISEZ-MOI.txt') $staging -Force

$zip = Join-Path $sortie "$nom.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Write-Host '==> Compression' -ForegroundColor Cyan
Compress-Archive -Path $staging -DestinationPath $zip -CompressionLevel Optimal

# Le dossier intermédiaire a fait son office : il n'a pas à traîner à côté de
# l'archive, où il inviterait à lancer l'app depuis le mauvais endroit.
Remove-Item $staging -Recurse -Force

$f = Get-Item $zip
Write-Host ''
Write-Host "==> Archive prête : $($f.FullName)" -ForegroundColor Green
Write-Host ("    {0:N1} Mo" -f ($f.Length / 1MB))
