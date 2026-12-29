<#
.SYNOPSIS
Richtet die Windows-Seite von shdft ein: herdr-app und .wslconfig.

.DESCRIPTION
Installiert herdr-app in fester Version nach %LOCALAPPDATA%\Programs\herdr-app (Prüfsumme steht hier), dazu
Startmenü-Eintrag und Benutzer-PATH. Eine vorhandene App bleibt, wie sie ist: Sie aktualisiert sich selbst.
Ihre Einstellungen legt install.sh in WSL ins Windows-Profil. Kopiert außerdem windows\.wslconfig nach
%USERPROFILE%\.wslconfig; eine abweichende vorhandene Datei wird vorher nach
%USERPROFILE%\.shdft-backup\<Zeitstempel>\ gesichert. Braucht keine Administratorrechte.
Mehrfach ausführbar: ein zweiter Lauf meldet jeden Schritt als unverändert.

.EXAMPLE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -WhatIf
Zeigt nur, was geschehen würde.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interaktives Installationsskript: die Statuszeilen sind für die Konsole bestimmt.')]
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
# Aus WSL aufgerufen ist die Ausgabe umgeleitet; ohne UTF-8 kämen die Umlaute dort verstümmelt an.
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.Encoding]::UTF8 }
$repo = $PSScriptRoot
$backupRoot = Join-Path $env:USERPROFILE ('.shdft-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$changedWslConfig = $false

# Statuszeilen gehen über Write-Host, damit Install-RepoFile nur seinen Rückgabewert liefert.
function Write-Status([string]$State, [string]$Path) {
    Write-Host ('  {0,-12} {1}' -f $State, $Path)
}

# Get-FileHash ist in Windows PowerShell 5.1 eine Skriptfunktion, die unter -WhatIf nichts liefert;
# der Vergleich muss im Trockenlauf aber laufen, deshalb direkt über .NET.
function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try { return [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stream)).Replace('-', '') }
    finally { $stream.Dispose() }
}

function Install-RepoFile {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param([string]$Source, [string]$Target)
    $rel = $Target.Substring($env:USERPROFILE.Length).TrimStart('\')
    $exists = Test-Path -LiteralPath $Target
    if ($exists -and (Get-Sha256 $Source) -eq (Get-Sha256 $Target)) {
        Write-Status 'unverändert' $rel
        return $false
    }
    $what = if ($exists) { 'sichern und durch die Repo-Fassung ersetzen' } else { 'aus dem Repo anlegen' }
    if (-not $PSCmdlet.ShouldProcess($Target, $what)) {
        return $false
    }
    if ($exists) {
        $saved = Join-Path $backupRoot $rel
        New-Item -ItemType Directory -Force -Path (Split-Path $saved) | Out-Null
        Copy-Item -LiteralPath $Target -Destination $saved
        Write-Status 'gesichert' "$rel -> $($saved.Substring($env:USERPROFILE.Length).TrimStart('\'))"
    }
    New-Item -ItemType Directory -Force -Path (Split-Path $Target) | Out-Null
    Copy-Item -LiteralPath $Source -Destination $Target -Force
    Write-Status 'geschrieben' $rel
    return $true
}

# Dieselben Orte wie beim Installer des Herstellers, damit die Selbstaktualisierung der App passt.
function Install-HerdrApp {
    [CmdletBinding(SupportsShouldProcess)]
    param()
    $version = '0.1.21'
    $sha256 = 'F3AA46D831B820315C5DF0A07BE39CBE7E88ADBC0C5FBD648AB3C357806621F1'
    $dir = Join-Path $env:LOCALAPPDATA 'Programs\herdr-app'
    $exe = Join-Path $dir 'herdr-app.exe'
    if ((Test-Path -LiteralPath $exe) -or (Get-Command herdr-app -ErrorAction SilentlyContinue)) {
        Write-Status 'unverändert' 'herdr-app ist da'
        return
    }
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($arch -ne 'AMD64') {
        Write-Status 'übersprungen' "herdr-app: für Windows auf $arch gibt es keine Fassung"
        return
    }
    if (-not $PSCmdlet.ShouldProcess($dir, "herdr-app $version installieren")) {
        return
    }
    # Neben dem Ziel statt in TEMP: Move-Item verschiebt Ordner nicht über Laufwerke hinweg.
    $tmp = Join-Path $env:LOCALAPPDATA "Programs\shdft-herdr-$PID"
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        $archive = Join-Path $tmp 'app.tar.gz'
        & curl.exe -fsSL --retry 3 -o $archive "https://releases.herdr.dev/app/$version/herdr-app-windows-x86_64.tar.gz"
        if ($LASTEXITCODE -ne 0) { throw 'Download von herdr-app fehlgeschlagen' }
        $actual = Get-Sha256 $archive
        if ($actual -ne $sha256) { throw "Prüfsumme von herdr-app stimmt nicht: erwartet $sha256, erhalten $actual" }
        # Das tar von Windows: das von Git Bash hält C:\ für einen entfernten Rechner.
        & (Join-Path $env:SystemRoot 'System32\tar.exe') -xzf $archive -C $tmp
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $tmp 'herdr-app\herdr-app.exe'))) { throw 'Das Archiv enthält keine vollständige App' }

        # Erst Startmenü und PATH, dann die App: Bricht etwas ab, holt der nächste Lauf alles nach.
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Herdr.lnk'))
        $link.TargetPath = $exe
        $link.WorkingDirectory = $env:USERPROFILE
        $link.Save()

        # Unausgewertet lesen und mit gleichem Typ schreiben, damit %VARIABLEN% im PATH erhalten bleiben.
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
        $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if (($raw -split ';') -notcontains $dir) {
            $kind = if ($key.GetValueNames() -contains 'Path') { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
            $key.SetValue('Path', (($raw.TrimEnd(';'), $dir) -ne '' -join ';'), $kind)
            # Das Setzen einer Benutzervariablen meldet laufenden Programmen die geänderte Umgebung.
            [Environment]::SetEnvironmentVariable('SHDFT_INSTALLING', '1', 'User')
            [Environment]::SetEnvironmentVariable('SHDFT_INSTALLING', $null, 'User')
        }
        $key.Close()

        if (Test-Path -LiteralPath $dir) { Remove-Item -Recurse -Force -LiteralPath $dir }
        Move-Item -LiteralPath (Join-Path $tmp 'herdr-app') -Destination $dir
    }
    finally {
        Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
    Write-Status 'installiert' "herdr-app $version"
}

Write-Host 'herdr-app und WSL-Einstellungen:'
Install-HerdrApp
$changedWslConfig = Install-RepoFile (Join-Path $repo 'windows\.wslconfig') (Join-Path $env:USERPROFILE '.wslconfig')

Write-Host ''
Write-Host 'Fertig. In herdr-app unter Settings, Machines die WSL-Distribution wählen und die App neu starten.'
if ($changedWslConfig) {
    Write-Host 'Die neue .wslconfig gilt erst nach einem Neustart von WSL: wsl --shutdown (beendet alle WSL-Sitzungen).'
}
Write-Host 'Nächste Schritte siehe README: install-font.ps1, danach install-admin.ps1 in einer Administrator-PowerShell.'
