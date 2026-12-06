# Oraleolvaso - az android mappa egyedi beallitasai (idempotens, a build.ps1 es a setup_and_build.ps1 hivja):
#   1) sajat alkalmazas-azonosito (hu.jenkyzulu.oraleolvaso) a flutter create-es hu.example.* helyett
#   2) valodi release alairas: a kulcsfajl a projekt MELLETT, az oraleolvaso-signing mappaba kerul
#      (a git nem latja). FONTOS: ezt a mappat mentsd el, kulcs nelkul nem lehet frissiteni a telepitett appot!

param([string]$ProjectDir = $PSScriptRoot)

$AppId = 'hu.jenkyzulu.oraleolvaso'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Info([string]$m) { Write-Host $m -ForegroundColor Gray }

$androidDir = Join-Path $ProjectDir 'android'
$gradle = Join-Path $androidDir 'app\build.gradle.kts'
if (-not (Test-Path $gradle)) { Info 'android_patch: nincs build.gradle.kts, kihagyva.'; return }

# ---------------------------------------------------------------- 1) alkalmazas-azonosito
$g = [IO.File]::ReadAllText($gradle)
$g0 = $g
$g = [regex]::Replace($g, 'namespace\s*=\s*"[^"]*"', "namespace = `"$AppId`"")
$g = [regex]::Replace($g, 'applicationId\s*=\s*"[^"]*"', "applicationId = `"$AppId`"")

$kotlinRoot = Join-Path $androidDir 'app\src\main\kotlin'
$activity = $null
if (Test-Path $kotlinRoot) {
    $activity = Get-ChildItem $kotlinRoot -Recurse -Filter 'MainActivity.kt' | Select-Object -First 1
}
if ($activity) {
    $src = [IO.File]::ReadAllText($activity.FullName)
    if ($src -notmatch "package\s+$([regex]::Escape($AppId))\b") {
        $newSrc = [regex]::Replace($src, '(?m)^package\s+[\w.]+', "package $AppId")
        $newDir = Join-Path $kotlinRoot ($AppId -replace '\.', '\')
        New-Item -ItemType Directory -Path $newDir -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $newDir 'MainActivity.kt'), $newSrc, $utf8)
        $oldDir = $activity.DirectoryName
        Remove-Item $activity.FullName -Force
        # a kiuruesedett regi csomagmappak torlese
        $d = Get-Item $oldDir
        while ($d.FullName.TrimEnd('\') -ne $kotlinRoot.TrimEnd('\') -and -not (Get-ChildItem $d.FullName -Force)) {
            $parent = $d.Parent
            Remove-Item $d.FullName -Force
            $d = $parent
        }
        Info "Alkalmazas-azonosito: $AppId"
    }
}

# ---------------------------------------------------------------- 2) release alairas
if ($g -notmatch 'keystoreProperties') {
    $imports = "import java.io.FileInputStream`r`nimport java.util.Properties`r`n`r`n"
    $prelude = @"
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }
"@
    $prelude = $prelude -replace "`r?`n", "`r`n"
    $g = ([regex]'(?m)^android\s*\{[ \t]*\r?\n?').Replace($g, ($prelude + "`r`n"), 1)
    $g = $imports + $g
    $g = $g -replace 'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")'
}
if ($g -ne $g0) { [IO.File]::WriteAllText($gradle, $g, $utf8) }

$signDir = Join-Path (Split-Path $ProjectDir -Parent) 'oraleolvaso-signing'
$propsHere = Join-Path $androidDir 'key.properties'
$propsSaved = Join-Path $signDir 'key.properties'
$jks = Join-Path $signDir 'oraleolvaso-release.jks'

if (-not (Test-Path $propsHere)) {
    if ((Test-Path $propsSaved) -and (Test-Path $jks)) {
        Copy-Item $propsSaved $propsHere -Force
        Info 'Release kulcs beallitasai visszamasolva az oraleolvaso-signing mappabol.'
    } else {
        $keytool = $null
        if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\keytool.exe'))) { $keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe' }
        elseif (Get-Command keytool -ErrorAction SilentlyContinue) { $keytool = (Get-Command keytool).Source }
        if (-not $keytool) { throw 'A keytool nem talalhato (JDK kell), nem tudok release kulcsot keszitem.' }
        New-Item -ItemType Directory -Path $signDir -Force | Out-Null
        $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
        $pw = -join (1..28 | ForEach-Object { $chars | Get-Random })
        if (Test-Path $jks) { Remove-Item $jks -Force }
        & $keytool -genkeypair -keystore $jks -alias oraleolvaso -keyalg RSA -keysize 2048 -validity 10000 `
            -storepass $pw -keypass $pw -dname 'CN=Oraleolvaso, O=Oraleolvaso, C=HU'
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $jks)) { throw 'A release kulcs letrehozasa nem sikerult.' }
        $storeFile = $jks -replace '\\', '/'
        $props = "storePassword=$pw`r`nkeyPassword=$pw`r`nkeyAlias=oraleolvaso`r`nstoreFile=$storeFile`r`n"
        [IO.File]::WriteAllText($propsSaved, $props, $utf8)
        Copy-Item $propsSaved $propsHere -Force
        Write-Host ''
        Write-Host "UJ RELEASE KULCS KESZULT: $signDir" -ForegroundColor Yellow
        Write-Host 'Ezt a mappat MENTSD EL (pl. felhobe, jelszokezelobe)! Ha elveszik, a telepitett app nem frissitheto.' -ForegroundColor Yellow
        Write-Host 'Ne tedd a GitHubra.' -ForegroundColor Yellow
        Write-Host ''
    }
}
