# Fabrique l'installateur Windows de KLR TECH — Gestion.
#
#   powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1
#
# Reconstruit d'abord l'application en release, puis compile le script Inno
# Setup. Reconstruire n'est pas optionnel : compiler le .iss seul
# empaquetterait le contenu actuel de build\windows\...\Release, qui peut
# dater d'une version antérieure du code.
#
# Prérequis : Flutter, et Inno Setup 6 (winget install JRSoftware.InnoSetup).

param(
    # Saute la reconstruction Flutter. À n'utiliser que si le build release
    # vient d'être fait à la main dans la même session.
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$racine = Split-Path -Parent $PSScriptRoot

# ── Version : une seule source, deux copies vérifiées ──────
# `pubspec.yaml` fait foi. `lib/core/version.dart` en porte une copie (Dart ne
# sait pas lire le pubspec à l'exécution sans dépendance supplémentaire) et le
# .iss en reçoit une par la ligne de commande. On refuse de construire si la
# copie Dart a divergé : sinon l'application afficherait une version et
# l'installateur en poserait une autre, sans que rien ne le signale.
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
if (-not (Test-Path (Join-Path $release 'klr_tech_app.exe'))) {
    throw "Build release introuvable dans $release"
}

# ISCC ne s'ajoute pas au PATH : on le cherche là où winget et l'installateur
# officiel le posent (par utilisateur, puis pour toute la machine).
$candidats = @(
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
)
$iscc = $candidats | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    throw "ISCC.exe introuvable. Installez Inno Setup 6 : winget install JRSoftware.InnoSetup"
}

Write-Host "==> Compilation de l'installateur ($iscc)" -ForegroundColor Cyan
& $iscc "/DAppVersion=$version" (Join-Path $PSScriptRoot 'klr_tech_app.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC a échoué (code $LASTEXITCODE)" }

$sortie = Get-ChildItem (Join-Path $PSScriptRoot 'output') -Filter '*.exe' |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
Write-Host ''
Write-Host "==> Installateur prêt : $($sortie.FullName)" -ForegroundColor Green
Write-Host ("    {0:N1} Mo" -f ($sortie.Length / 1MB))
