# Oraleolvaso - kiadas keszito script: verzio emeles, forditas, forras + release feltoltes GitHubra.
#
# Hasznalat (a publish.bat-on keresztul):
#   publish.bat                   patch verzio emeles (0.1.0 -> 0.1.1)
#   publish.bat minor             minor emeles (0.1.1 -> 0.2.0)
#   publish.bat major             major emeles (0.2.0 -> 1.0.0)
#   publish.bat patch tulaj/repo  elso alkalommal a GitHub repo megadasa
#   publish.bat patch tulaj/repo private   privat repo (a frissites-kereso csak nyilvanossal mukodik!)
#
# Elofeltetel: git es GitHub CLI (gh) telepitve, "gh auth login" elvegezve.
# A kiadas leirasat a RELEASE_NOTES.md fajlbol veszi (fejlesztesenkor ezt kell kitolteni).

param(
    [string]$Bump = 'patch',
    [string]$Repo = '',
    [string]$Visibility = 'public'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$ProjectDir = $PSScriptRoot
Set-Location $ProjectDir
$utf8 = New-Object System.Text.UTF8Encoding($false)

Start-Transcript -Path (Join-Path $ProjectDir 'publish.log') -Force | Out-Null

function Step([string]$m) { Write-Host ""; Write-Host "=== $m ===" -ForegroundColor Cyan }
function Info([string]$m) { Write-Host $m -ForegroundColor Gray }
function ReadText([string]$p) { [IO.File]::ReadAllText($p, $utf8) }
function WriteText([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, $utf8) }

function Exec {
    param([string]$File, [string[]]$Arguments)
    Write-Host "> $File $($Arguments -join ' ')" -ForegroundColor DarkGray
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) { throw "A(z) '$File' parancs hibaval tert vissza (kod: $LASTEXITCODE)." }
}

$pubspecPath = Join-Path $ProjectDir 'pubspec.yaml'
$infoPath    = Join-Path $ProjectDir 'lib\build_info.dart'
$logPath     = Join-Path $ProjectDir 'CHANGELOG.md'
$notesPath   = Join-Path $ProjectDir 'RELEASE_NOTES.md'
$apkPath     = Join-Path $ProjectDir 'oraleolvaso-release.apk'

$backup = @{}
$committed = $false
$failed = $false
$noteTemplate = "<!--`r`nIde ird a kovetkezo kiadas ujdonsagait (magyarul, felsorolasban).`r`nA publish.bat ezt hasznalja a GitHub kiadas leirasanak es a CHANGELOG.md-nek.`r`n-->`r`n"

try {
    Step 'Kornyezet ellenorzese'
    foreach ($extra in @('C:\Program Files\Git\cmd', 'C:\Program Files\GitHub CLI')) {
        if (Test-Path $extra) { $env:Path = "$env:Path;$extra" }
    }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw 'A git nincs telepitve. Telepites: winget install --id Git.Git   (utana nyiss uj ablakot)'
    }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw 'A GitHub CLI (gh) nincs telepitve. Telepites: winget install --id GitHub.cli   (utana nyiss uj ablakot)'
    }
    & gh auth status 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'Nem vagy bejelentkezve a GitHubra. Futtasd: gh auth login   (utana inditsd ujra a publish.bat-ot)'
    }
    if (@('patch', 'minor', 'major') -notcontains $Bump.ToLower()) {
        throw "Ismeretlen verzio emeles: '$Bump'. Hasznalhato: patch, minor, major."
    }
    $Bump = $Bump.ToLower()
    if (@('public', 'private') -notcontains $Visibility.ToLower()) {
        throw "Ismeretlen lathatosag: '$Visibility'. Hasznalhato: public, private."
    }
    $Visibility = $Visibility.ToLower()

    Step 'Ujdonsagok leirasa'
    if (-not (Test-Path $notesPath)) { throw "Hianyzik a RELEASE_NOTES.md. Ird bele az uj verzio ujdonsagait." }
    $notes = ([regex]::Replace((ReadText $notesPath), '(?s)<!--.*?-->', '')).Trim()
    if ($notes.Length -eq 0) {
        throw 'A RELEASE_NOTES.md ures. Ird bele, mi valtozott az uj verzioban, es futtasd ujra.'
    }
    Info $notes

    Step 'GitHub repo'
    if (-not (Test-Path (Join-Path $ProjectDir '.git'))) {
        Exec git @('init', '-b', 'main')
    }
    $origin = (& git remote get-url origin 2>$null)
    if ($LASTEXITCODE -ne 0) { $origin = '' }
    if ($Repo -eq '' -and $origin) { $Repo = $origin }
    if ($Repo -eq '') { $Repo = Read-Host 'GitHub repo (tulajdonos/nev, pl. kisjanos/oraleolvaso)' }
    $Repo = $Repo.Trim() -replace '^https?://(www\.)?github\.com/', '' -replace '\.git$', '' -replace '/+$', ''
    if ($Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
        throw "Ervenytelen repo nev: '$Repo'. Alak: tulajdonos/nev"
    }
    Info "Repo: $Repo"

    Step 'Uj verzio'
    $pub = ReadText $pubspecPath
    $m = [regex]::Match($pub, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)')
    if (-not $m.Success) { throw 'A pubspec.yaml-ban nem talalom a "version: x.y.z+n" sort.' }
    $maj = [int]$m.Groups[1].Value; $min = [int]$m.Groups[2].Value
    $pat = [int]$m.Groups[3].Value; $bld = [int]$m.Groups[4].Value
    $old = "$maj.$min.$pat"
    switch ($Bump) {
        'major' { $maj++; $min = 0; $pat = 0 }
        'minor' { $min++; $pat = 0 }
        default { $pat++ }
    }
    $bld++
    $ver = "$maj.$min.$pat"
    $tag = "v$ver"
    Write-Host "Verzio: $old -> $ver (build $bld), tag: $tag" -ForegroundColor Green
    $existing = (& git tag --list $tag)
    if ($existing) { throw "A(z) $tag tag mar letezik. Allitsd be kezzel a pubspec.yaml verziojat egy nagyobb ertekre." }

    $backup[$pubspecPath] = $pub
    $backup[$infoPath] = ReadText $infoPath
    if (Test-Path $logPath) { $backup[$logPath] = ReadText $logPath }

    $newPub = [regex]::Replace($pub, '(?m)^version:\s*\S+', "version: $ver+$bld")
    WriteText $pubspecPath $newPub
    $stamp = (Get-Date).ToString('yyyy.MM.dd HH:mm')
    $info = $backup[$infoPath]
    $info = [regex]::Replace($info, "kAppVersion = '[^']*'", "kAppVersion = '$ver'")
    $info = [regex]::Replace($info, "kSourceStamp = '[^']*'", "kSourceStamp = '$stamp'")
    $info = [regex]::Replace($info, "kGithubRepo = '[^']*'", "kGithubRepo = '$Repo'")
    WriteText $infoPath $info

    Step 'Forditas (build.bat)'
    if (Test-Path $apkPath) { Remove-Item $apkPath -Force }
    $env:METER_NOPAUSE = '1'
    & cmd.exe /c "`"$ProjectDir\build.bat`" release"
    $rc = $LASTEXITCODE
    Remove-Item Env:\METER_NOPAUSE -ErrorAction SilentlyContinue
    if ($rc -ne 0 -or -not (Test-Path $apkPath)) {
        throw 'A forditas nem sikerult, ezert nem toltok fel semmit. A hiba reszletei: build.log'
    }
    $mb = [math]::Round((Get-Item $apkPath).Length / 1MB, 1)
    Write-Host "Sikeres forditas: $apkPath ($mb MB)" -ForegroundColor Green

    Step 'CHANGELOG.md frissitese'
    $entry = "## $tag ($((Get-Date).ToString('yyyy-MM-dd')))`r`n`r`n$notes`r`n`r`n"
    if ($backup.ContainsKey($logPath)) {
        $cl = $backup[$logPath]
        $first = [regex]::Match($cl, '(?m)^## ')
        if ($first.Success) { $cl = $cl.Insert($first.Index, $entry) } else { $cl = $cl.TrimEnd() + "`r`n`r`n" + $entry }
    } else {
        $cl = "# Valtozasok`r`n`r`n" + $entry
    }
    WriteText $logPath $cl

    Step 'Git: commit es tag'
    $gitName = (& git config user.name)
    if (-not $gitName) {
        $login = (& gh api user --jq .login)
        $uid = (& gh api user --jq .id)
        Exec git @('config', 'user.name', "$login")
        Exec git @('config', 'user.email', "$uid+$login@users.noreply.github.com")
    }
    $msgFile = Join-Path $env:TEMP 'oraleolvaso_commit_msg.txt'
    WriteText $msgFile ("Oraleolvaso $tag`r`n`r`n$notes`r`n")
    Exec git @('add', '-A')
    Exec git @('commit', '-F', $msgFile)
    Exec git @('tag', '-a', $tag, '-F', $msgFile)
    $committed = $true

    Step 'Feltoltes GitHubra'
    & gh repo view $Repo 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Info "A(z) $Repo repo meg nem letezik, letrehozom ($Visibility)."
        Exec gh @('repo', 'create', $Repo, "--$Visibility", '--description', 'Oraleolvaso - gaz, viz es villanyora leolvaso Android alkalmazas')
    }
    & git remote get-url origin 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Exec git @('remote', 'add', 'origin', "https://github.com/$Repo.git") }
    else { Exec git @('remote', 'set-url', 'origin', "https://github.com/$Repo.git") }
    Exec gh @('auth', 'setup-git')
    Exec git @('branch', '-M', 'main')
    Exec git @('push', '-u', 'origin', 'main')
    Exec git @('push', 'origin', $tag)

    Step 'GitHub release'
    $relNotes = Join-Path $env:TEMP 'oraleolvaso_release_notes.md'
    WriteText $relNotes ($notes + "`r`n")
    Exec gh @('release', 'create', $tag, $apkPath, '--repo', $Repo, '--title', "Oraleolvaso $tag", '--notes-file', $relNotes, '--verify-tag')

    # kovetkezo kiadas leirasa: ures sablon
    WriteText $notesPath $noteTemplate

    Write-Host ""
    Write-Host "KESZ! $tag kiadva: https://github.com/$Repo/releases/tag/$tag" -ForegroundColor Green
    Write-Host 'A RELEASE_NOTES.md uresre allt, a kovetkezo kiadas ujdonsagait ide kell irni.' -ForegroundColor Gray
}
catch {
    $failed = $true
    Write-Host ""
    Write-Host "HIBA: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $committed) {
        foreach ($k in $backup.Keys) { WriteText $k $backup[$k] }
        if (-not $backup.ContainsKey($logPath) -and (Test-Path $logPath)) { Remove-Item $logPath -Force }
        Write-Host 'A verzioszam es a fajlok az eredeti allapotba visszaallitva, nem kerult fel semmi a GitHubra.' -ForegroundColor Yellow
    } else {
        Write-Host "A commit es a(z) $tag tag helyben elkeszult, de a feltoltes nem fejezodott be." -ForegroundColor Yellow
        Write-Host 'Javitsd a hibat (pl. gh auth login), majd kezzel:' -ForegroundColor Yellow
        Write-Host "  git push -u origin main" -ForegroundColor Yellow
        Write-Host "  git push origin $tag" -ForegroundColor Yellow
        Write-Host "  gh release create $tag oraleolvaso-release.apk --title `"Oraleolvaso $tag`" --notes-file RELEASE_NOTES.md" -ForegroundColor Yellow
    }
    Write-Host "A teljes naplo: $ProjectDir\publish.log" -ForegroundColor Red
}
finally {
    Stop-Transcript | Out-Null
}
if ($failed) { exit 1 }
