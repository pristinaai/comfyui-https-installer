param(
    [string]$InstallRoot = "$env:USERPROFILE\AI\ComfyUI-API-HTTPS",
    [string]$TailscaleAuthKey = "",
    [switch]$Console
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$script:UseConsoleUi = $true
$script:GuiLogSink = $null
$script:GuiStepSink = $null
$script:GuiProgressSink = $null

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigRoot = Join-Path $ScriptRoot "config"
$PayloadRoot = Join-Path $ScriptRoot "payload"
$script:DefaultInstallRoot = $InstallRoot

function Initialize-InstallPaths {
    param([Parameter(Mandatory)][string]$Root)

    $script:InstallRoot = [System.IO.Path]::GetFullPath($Root)
    $script:BinRoot = Join-Path $script:InstallRoot "bin"
    $script:LogRoot = Join-Path $script:InstallRoot "logs"
    $script:StatePath = Join-Path $script:InstallRoot "installer-state.json"

    New-Directory -Path $script:InstallRoot
    New-Directory -Path $script:BinRoot
    New-Directory -Path $script:LogRoot

    $script:InstallLog = Join-Path $script:LogRoot "install.log"
}

function New-Directory {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

Initialize-InstallPaths -Root $InstallRoot

function Write-InstallLog {
    param([Parameter(Mandatory)][string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Add-Content -LiteralPath $script:InstallLog -Value $line
}

function Write-Info {
    param([Parameter(Mandatory)][string]$Message)
    Write-InstallLog $Message
    if ($null -ne $script:GuiLogSink) {
        & $script:GuiLogSink $Message
    }
    elseif ($script:UseConsoleUi) {
        Write-Host $Message
    }
}

function Write-InstallerProgress {
    param(
        [int]$Percent,
        [string]$Message
    )

    if ($null -ne $script:GuiProgressSink) {
        & $script:GuiProgressSink $Percent $Message
    }
    elseif ($script:UseConsoleUi -and -not [string]::IsNullOrWhiteSpace($Message)) {
        Write-Host $Message
    }
}

function Format-ByteSize {
    param([double]$Bytes)

    if ($Bytes -ge 1GB) {
        return ("{0:N2} GB" -f ($Bytes / 1GB))
    }
    if ($Bytes -ge 1MB) {
        return ("{0:N1} MB" -f ($Bytes / 1MB))
    }
    if ($Bytes -ge 1KB) {
        return ("{0:N1} KB" -f ($Bytes / 1KB))
    }
    return ("{0:N0} bytes" -f $Bytes)
}

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-InstallLog "== $Title =="
    if ($script:UseConsoleUi) {
        Write-Host ""
        Write-Host "------------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host $Title -ForegroundColor Cyan
        Write-Host "------------------------------------------------------------" -ForegroundColor DarkGray
    }
}

function Write-Welcome {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host " ComfyUI API + HTTPS Installer" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "This installer will guide you one step at a time."
    Write-Host ""
    Write-Host "In simple terms, it can:"
    Write-Host "  - Install ComfyUI as a local API server."
    Write-Host "  - Add HTTPS on this computer with Caddy."
    Write-Host "  - Add private remote HTTPS with Tailscale."
    Write-Host "  - Download optional models and custom nodes from config files."
    Write-Host ""
    Write-Host "Before anything is installed, you will see a clear review screen."
    Write-Host "You can cancel there if anything looks wrong."
    Write-Host ""
}

function Write-Step {
    param(
        [Parameter(Mandatory)][string]$Title,
        [string]$Explanation = ""
    )

    Write-InstallLog "== $Title =="
    if ($null -ne $script:GuiStepSink) {
        & $script:GuiStepSink $Title $Explanation
    }
    if ($script:UseConsoleUi) {
        Write-Section $Title
        if (-not [string]::IsNullOrWhiteSpace($Explanation)) {
            Write-Host $Explanation
            Write-Host ""
        }
    }
}

function Write-PlainItem {
    param(
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$Value
    )

    if ($script:UseConsoleUi) {
        Write-Host ("  {0}: {1}" -f $Label, $Value)
    }
}

function Read-YesNo {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [bool]$DefaultYes = $false
    )

    $suffix = if ($DefaultYes) { "[Y/n]" } else { "[y/N]" }
    while ($true) {
        $answer = Read-Host "$Prompt $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) {
            return $DefaultYes
        }
        switch ($answer.Trim().ToLowerInvariant()) {
            "y" { return $true }
            "yes" { return $true }
            "n" { return $false }
            "no" { return $false }
            default { Write-Host "Please answer Y or N." -ForegroundColor Yellow }
        }
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-CommandExists {
    param([Parameter(Mandatory)][string]$Name)
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Test-ComfyUIInstallRoot {
    param([Parameter(Mandatory)][string]$Root)

    $comfyMain = Join-Path $Root "ComfyUI\main.py"
    $pythonExe = Join-Path $Root "python_embeded\python.exe"
    return (Test-Path -LiteralPath $comfyMain) -and (Test-Path -LiteralPath $pythonExe)
}

function Resolve-ComfyUIInstallRoot {
    param([Parameter(Mandatory)][string]$SelectedPath)

    if (-not (Test-Path -LiteralPath $SelectedPath)) {
        throw "Folder does not exist: $SelectedPath"
    }

    $resolved = [System.IO.Path]::GetFullPath($SelectedPath)
    if (Test-ComfyUIInstallRoot -Root $resolved) {
        return $resolved
    }

    if ((Split-Path -Leaf $resolved) -eq "ComfyUI") {
        $parent = Split-Path -Parent $resolved
        if (Test-ComfyUIInstallRoot -Root $parent) {
            return $parent
        }
    }

    throw "Not a valid ComfyUI portable folder. Select the folder that contains ComfyUI\main.py and python_embeded\python.exe."
}

function Resolve-FreshInstallRoot {
    param([string]$SelectedPath)

    if ([string]::IsNullOrWhiteSpace($SelectedPath)) {
        return [System.IO.Path]::GetFullPath($script:DefaultInstallRoot)
    }

    $trimmed = $SelectedPath.Trim()
    if (Test-Path -LiteralPath $trimmed -PathType Leaf) {
        throw "Install path must be a folder, not a file: $trimmed"
    }

    return [System.IO.Path]::GetFullPath($trimmed)
}

function Backup-FileBeforeWrite {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    $dir = Split-Path -Parent $Path
    $base = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $ext = [System.IO.Path]::GetExtension($Path)
    $backupName = "${base} (backup)${ext}"
    $backupPath = Join-Path $dir $backupName

    if (Test-Path -LiteralPath $backupPath) {
        $stamp = Get-Date -Format "yyyy-MM-dd HHmmss"
        $backupName = "${base} (backup ${stamp})${ext}"
        $backupPath = Join-Path $dir $backupName
    }

    Copy-Item -LiteralPath $Path -Destination $backupPath -Force
    Write-Info "Backed up existing file to: $backupPath"
    return $backupPath
}

function Set-FileContentWithBackup {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content,
        [string]$Encoding = "ASCII"
    )

    Backup-FileBeforeWrite -Path $Path
    Set-Content -LiteralPath $Path -Encoding $Encoding -Value $Content
}

function Read-JsonFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$DefaultValue
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        return $DefaultValue
    }
    $content = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($content)) {
        return $DefaultValue
    }
    return $content | ConvertFrom-Json
}

function Get-ConfigSources {
    $sourcesPath = Join-Path $ConfigRoot "sources.json"
    $sources = Read-JsonFile -Path $sourcesPath -DefaultValue ([pscustomobject]@{})
    if (-not ($sources.PSObject.Properties.Name -contains "comfyuiArchiveUrl")) {
        $sources | Add-Member -NotePropertyName "comfyuiArchiveUrl" -NotePropertyValue "https://github.com/comfyanonymous/ComfyUI/releases/latest/download/ComfyUI_windows_portable_nvidia.7z"
    }
    if (-not ($sources.PSObject.Properties.Name -contains "comfyuiArchiveNote")) {
        $sources | Add-Member -NotePropertyName "comfyuiArchiveNote" -NotePropertyValue "Official ComfyUI Windows portable NVIDIA package. Edit this URL for AMD, Intel, or older NVIDIA CUDA builds."
    }
    if (-not ($sources.PSObject.Properties.Name -contains "caddyDownloadUrl")) {
        $sources | Add-Member -NotePropertyName "caddyDownloadUrl" -NotePropertyValue "https://caddyserver.com/api/download?os=windows&arch=amd64"
    }
    if (-not ($sources.PSObject.Properties.Name -contains "tailscaleMsiUrl")) {
        $sources | Add-Member -NotePropertyName "tailscaleMsiUrl" -NotePropertyValue "https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi"
    }
    return $sources
}

function Get-BrandingConfig {
    $brandingPath = Join-Path $ConfigRoot "branding.json"
    $branding = Read-JsonFile -Path $brandingPath -DefaultValue ([pscustomobject]@{})

    $defaults = @{
        supportUrl = ""
        supportLabel = "Documentation"
        contactUrl = ""
        contactLabel = "Contact"
        logo = "assets/logo.png"
        welcomeImage = "assets/welcome.png"
    }

    foreach ($key in $defaults.Keys) {
        if (-not ($branding.PSObject.Properties.Name -contains $key) -or $null -eq $branding.$key) {
            $branding | Add-Member -NotePropertyName $key -NotePropertyValue $defaults[$key] -Force
        }
    }

    return $branding
}

function Get-InstallerAssetPath {
    param([string]$RelativePath)

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        return $null
    }

    $fullPath = if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        $RelativePath
    }
    else {
        Join-Path $ScriptRoot $RelativePath
    }

    if (Test-Path -LiteralPath $fullPath) {
        return $fullPath
    }

    return $null
}

function Get-InstallerTermsText {
    $termsPath = Join-Path $ConfigRoot "terms.txt"
    if (Test-Path -LiteralPath $termsPath) {
        return (Get-Content -LiteralPath $termsPath -Raw).Trim()
    }

    return @"
COMFYUI API + HTTPS INSTALLER
END USER LICENSE AGREEMENT (EULA)

By using this Installer, you agree that Pristina, IRLABS, and Autorun provide it as-is and are not liable for any problems, issues, or damage arising from its use, to the fullest extent permitted by law. See config\terms.txt for the full Agreement.
"@
}

function Accept-InstallerTerms {
    Write-Step -Title "Step 5 - EULA and Terms" -Explanation "Please read and accept the End User License Agreement before installing."

    if ($script:UseConsoleUi) {
        Write-Host ""
        Write-Host (Get-InstallerTermsText)
        Write-Host ""
    }

    return Read-YesNo -Prompt "I have read and agree to the End User License Agreement (EULA)" -DefaultYes $false
}

function Get-SafeDestinationPath {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$RelativePath
    )

    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        throw "Destination must be relative: $RelativePath"
    }

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    $destFull = [System.IO.Path]::GetFullPath((Join-Path $Root $RelativePath))
    if (-not $destFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Destination escapes install root: $RelativePath"
    }
    return $destFull
}

function Invoke-Download {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$OutFile,
        [string]$LogName = "install.log"
    )

    $logPath = Join-Path $LogRoot $LogName
    New-Directory -Path (Split-Path -Parent $OutFile)
    Add-Content -LiteralPath $logPath -Value "Downloading $Url to $OutFile"

    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.UserAgent = "Pristina-ComfyUI-Installer"
    $request.AllowAutoRedirect = $true
    $response = $null
    $responseStream = $null
    $fileStream = $null

    try {
        $response = $request.GetResponse()
        $totalBytes = [double]$response.ContentLength
        $responseStream = $response.GetResponseStream()
        $fileStream = [System.IO.File]::Open($OutFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $buffer = New-Object byte[] (1024 * 1024)
        $downloaded = 0.0
        $lastPercent = -1
        $lastLogTime = Get-Date

        if ($totalBytes -gt 0) {
            Write-Info ("Download size: {0}" -f (Format-ByteSize -Bytes $totalBytes))
        }
        else {
            Write-Info "Download size unknown."
        }

        while (($read = $responseStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $fileStream.Write($buffer, 0, $read)
            $downloaded += $read

            if ($totalBytes -gt 0) {
                $percent = [Math]::Min(100, [int][Math]::Floor(($downloaded / $totalBytes) * 100))
                $message = "Downloading: $(Format-ByteSize -Bytes $downloaded) / $(Format-ByteSize -Bytes $totalBytes) ($percent%)"
                if ($percent -ne $lastPercent) {
                    Write-InstallerProgress -Percent $percent -Message $message
                    $lastPercent = $percent
                }
                if (((Get-Date) - $lastLogTime).TotalSeconds -ge 10 -or $percent -eq 100) {
                    Write-InstallLog $message
                    $lastLogTime = Get-Date
                }
            }
            else {
                $message = "Downloading: $(Format-ByteSize -Bytes $downloaded)"
                Write-InstallerProgress -Percent -1 -Message $message
                if (((Get-Date) - $lastLogTime).TotalSeconds -ge 10) {
                    Write-InstallLog $message
                    $lastLogTime = Get-Date
                }
            }
        }
    }
    finally {
        if ($fileStream) { $fileStream.Dispose() }
        if ($responseStream) { $responseStream.Dispose() }
        if ($response) { $response.Dispose() }
    }

    Write-InstallerProgress -Percent 100 -Message "Download complete."
    Write-Info "Download complete: $OutFile"
}

function Expand-InstallerArchive {
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    $lowerPath = $ArchivePath.ToLowerInvariant()
    if ($lowerPath.EndsWith(".zip")) {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $DestinationPath -Force
        return
    }

    if ($lowerPath.EndsWith(".7z")) {
        if (-not (Test-CommandExists -Name "tar.exe")) {
            throw "ComfyUI portable is a .7z archive. Windows tar.exe was not found, so this machine cannot extract it automatically. Install 7-Zip manually or use an existing ComfyUI folder."
        }

        Write-Info "Extracting .7z archive with Windows tar.exe."
        & tar.exe -xf $ArchivePath -C $DestinationPath
        if ($LASTEXITCODE -ne 0) {
            throw "Could not extract ComfyUI .7z archive with tar.exe. Install 7-Zip manually or use an existing ComfyUI folder."
        }
        return
    }

    throw "Unsupported ComfyUI archive type. Supported types: .zip and .7z"
}

function Get-FileSha256 {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Wait-HttpReady {
    param(
        [Parameter(Mandatory)][string]$Url,
        [int]$TimeoutSeconds = 120
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 5 | Out-Null
            return $true
        }
        catch {
            Start-Sleep -Seconds 2
        }
    }
    return $false
}

function Wait-TcpPortReady {
    param(
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutSeconds = 60
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $client = [System.Net.Sockets.TcpClient]::new()
        try {
            $async = $client.BeginConnect($HostName, $Port, $null, $null)
            if ($async.AsyncWaitHandle.WaitOne(2000)) {
                $client.EndConnect($async)
                return $true
            }
        }
        catch {
        }
        finally {
            $client.Close()
        }
        Start-Sleep -Seconds 2
    }
    return $false
}

function Select-InstallLocation {
    Write-Step -Title "Step 1 - Choose install folder" -Explanation "Pick a fresh install location, or point to an existing ComfyUI portable folder. Existing installs are left in place; the installer adds API/HTTPS scripts there."

    Write-Host "1. Fresh install to a folder"
    Write-Host "2. Use my existing ComfyUI folder"
    Write-Host ""

    while ($true) {
        $choice = Read-Host "Choose 1 or 2"
        switch ($choice.Trim()) {
            "1" {
                $folder = Read-Host "Enter install folder (press Enter for default: $script:DefaultInstallRoot)"
                try {
                    $resolved = Resolve-FreshInstallRoot -SelectedPath $folder
                    Initialize-InstallPaths -Root $resolved
                    Write-Host "Fresh install folder: $script:InstallRoot" -ForegroundColor Green
                    return [pscustomobject]@{ UseExistingInstall = $false }
                }
                catch {
                    Write-Host $_.Exception.Message -ForegroundColor Yellow
                }
            }
            "2" {
                while ($true) {
                    $folder = Read-Host "Enter the full path to your ComfyUI folder"
                    if ([string]::IsNullOrWhiteSpace($folder)) {
                        Write-Host "Please enter a folder path." -ForegroundColor Yellow
                        continue
                    }
                    try {
                        $resolved = Resolve-ComfyUIInstallRoot -SelectedPath $folder.Trim()
                        Initialize-InstallPaths -Root $resolved
                        Write-Host "Using existing install: $script:InstallRoot" -ForegroundColor Green
                        return [pscustomobject]@{ UseExistingInstall = $true }
                    }
                    catch {
                        Write-Host $_.Exception.Message -ForegroundColor Yellow
                    }
                }
            }
            default { Write-Host "Please choose 1 or 2." -ForegroundColor Yellow }
        }
    }
}

function Select-AccessMode {
    Write-Step -Title "Step 2 - Choose how you want to access ComfyUI" -Explanation "ComfyUI will always run privately on this computer first. These options only decide whether to add HTTPS access on top."
    Write-Host "1. Local HTTPS with Caddy"
    Write-Host "   Use this if API clients run on this same Windows machine."
    Write-Host "   Opens: https://localhost:8443"
    Write-Host ""
    Write-Host "2. Anywhere HTTPS with Tailscale"
    Write-Host "   Use this if you want private remote access through your Tailscale account."
    Write-Host "   Opens: https://<this-machine>.<your-tailnet>.ts.net"
    Write-Host ""
    Write-Host "3. Both"
    Write-Host "   Gives you local HTTPS and private remote HTTPS."
    Write-Host ""
    Write-Host "4. No HTTPS proxy (API only - not compatible with Autorun)"
    Write-Host "   Only starts ComfyUI locally at http://127.0.0.1:8188"
    Write-Host "   Not compatible with Autorun. Autorun requires a secure HTTPS connection."
    Write-Host ""

    while ($true) {
        $choice = Read-Host "Choose 1, 2, 3, or 4"
        switch ($choice.Trim()) {
            "1" { return "Caddy" }
            "2" { return "Tailscale" }
            "3" { return "Both" }
            "4" { return "None" }
            default { Write-Host "Please choose 1, 2, 3, or 4." -ForegroundColor Yellow }
        }
    }
}

function Get-InstallChoices {
    $location = Select-InstallLocation
    $mode = Select-AccessMode
    $useCaddy = $mode -in @("Caddy", "Both")
    $useTailscale = $mode -in @("Tailscale", "Both")

    $autoStartLocal = $false
    $autoStartComfy = $false

    if ($useCaddy) {
        Write-Step -Title "Step 3 - Startup choice" -Explanation "If you say yes, Windows will start ComfyUI and Caddy when you log in. If you say no, you can still start them with the desktop shortcut."
        $autoStartLocal = Read-YesNo -Prompt "Auto-start ComfyUI + Caddy at Windows login?"
    }
    if ($useTailscale -and -not $useCaddy) {
        Write-Step -Title "Step 3 - Startup choice" -Explanation "Tailscale normally runs as a Windows service. This question only controls whether ComfyUI starts when you log in."
        $autoStartComfy = Read-YesNo -Prompt "Auto-start ComfyUI at Windows login?"
    }
    elseif ($useTailscale -and $useCaddy) {
        $autoStartComfy = $autoStartLocal
    }
    if (-not $useCaddy -and -not $useTailscale) {
        Write-Step -Title "Step 3 - Startup choice" -Explanation "If you say yes, Windows will start the ComfyUI API server when you log in. If you say no, you can start it manually."
        $autoStartComfy = Read-YesNo -Prompt "Auto-start ComfyUI API server at Windows login?"
    }

    return New-InstallChoices -Mode $mode -AutoStartLocal $autoStartLocal -AutoStartComfy $autoStartComfy -UseExistingInstall $location.UseExistingInstall
}

function Get-InstallManifestText {
    param(
        [Parameter(Mandatory)]$Choices,
        [Parameter(Mandatory)]$Sources
    )

    $isAdmin = Test-IsAdmin
    $bundledComfy = (Test-Path -LiteralPath (Join-Path $PayloadRoot "ComfyUI")) -and
        (Test-Path -LiteralPath (Join-Path $PayloadRoot "python_embeded"))

    $lines = [System.Collections.Generic.List[string]]::new()
    $add = { param($t) $lines.Add($t) }

    & $add "Nothing has been installed yet. Review what will happen:"
    & $add ""
    & $add "Install folder: $InstallRoot"
    if ($Choices.UseExistingInstall) {
        & $add "Install type: use existing ComfyUI folder (no ComfyUI download)"
    }
    else {
        & $add "Install type: fresh install"
    }
    & $add "Selected mode: $($Choices.Mode)"
    & $add "ComfyUI local address: http://127.0.0.1:8188"
    & $add "ComfyUI listen host: 0.0.0.0"
    & $add "Raw LAN exposure: Yes - ComfyUI also listens on this PC's LAN IP at port 8188"
    & $add ""
    & $add "ComfyUI:"
    if ($Choices.UseExistingInstall -and (Test-ComfyUIInstallRoot -Root $InstallRoot)) {
        & $add "  Use existing install at this folder (no download)"
    }
    elseif ((Test-Path -LiteralPath (Join-Path $InstallRoot "ComfyUI")) -and (Test-Path -LiteralPath (Join-Path $InstallRoot "python_embeded"))) {
        & $add "  Already present in install folder (skip download)"
    }
    elseif ($bundledComfy) {
        & $add "  Copy bundled payload\ComfyUI and payload\python_embeded"
    }
    elseif (-not [string]::IsNullOrWhiteSpace($Sources.comfyuiArchiveUrl)) {
        & $add "  Download and extract portable archive: $($Sources.comfyuiArchiveUrl)"
        if (-not [string]::IsNullOrWhiteSpace($Sources.comfyuiArchiveNote)) {
            & $add "  Note: $($Sources.comfyuiArchiveNote)"
        }
    }
    else {
        & $add "  WARNING: ComfyUI source is missing"
        & $add "  Add payload folders or set comfyuiArchiveUrl in config\sources.json"
    }
    & $add ""

    if ($Choices.UseCaddy) {
        & $add "Caddy (local HTTPS):"
        & $add "  Reuse existing caddy.exe if found; otherwise download from $($Sources.caddyDownloadUrl)"
        & $add "  URL: https://localhost:8443"
        & $add "  Autorun: copy this URL into Autorun if Autorun runs on this PC"
        & $add "  Certificate trust: will try (Administrator may be needed)"
        & $add "  Running as Administrator: $isAdmin"
    }
    else {
        & $add "Caddy: skipped"
    }
    & $add ""

    if ($Choices.UseTailscale) {
        & $add "Tailscale (private remote HTTPS):"
        & $add "  Reuse existing Tailscale if found; otherwise install from $($Sources.tailscaleMsiUrl)"
        if ([string]::IsNullOrWhiteSpace($TailscaleAuthKey)) {
            & $add "  Account required: yes"
            & $add "  Login: interactive Tailscale sign-in; create or sign into an account if prompted"
        }
        else {
            & $add "  Login: auth key supplied by parameter"
        }
        & $add "  Serve target: http://127.0.0.1:8188"
        & $add "  Public internet: No Funnel"
    }
    else {
        & $add "Tailscale: skipped"
    }
    & $add ""

    if (-not $Choices.UseCaddy -and -not $Choices.UseTailscale) {
        & $add "Autorun compatibility:"
        & $add "  Not compatible with Autorun."
        & $add "  Autorun requires a secure HTTPS connection."
        & $add "  Choose Caddy, Tailscale, or Both if you need Autorun support."
        & $add ""
    }

    if ($Choices.AutoStartLocal) {
        & $add "Startup: ComfyUI + Caddy at Windows login"
    }
    elseif ($Choices.AutoStartComfy) {
        & $add "Startup: ComfyUI at Windows login"
    }
    else {
        & $add "Startup: none (use desktop shortcuts later)"
    }
    & $add ""
    & $add "Models/custom nodes:"
    & $add "  Enabled entries in config\models.json and config\custom_nodes.json will be downloaded."
    & $add "  Disabled entries are skipped."
    & $add ""
    & $add "Start scripts:"
    & $add "  Existing .bat files are backed up as 'name (backup).bat' before changes."

    return ($lines -join [Environment]::NewLine)
}

function Show-InstallManifest {
    param(
        [Parameter(Mandatory)]$Choices,
        [Parameter(Mandatory)]$Sources
    )

    Write-Step -Title "Step 4 - Review before install" -Explanation "Nothing has been installed yet. Please review this short summary."
    if ($script:UseConsoleUi) {
        Write-Host ""
        Write-Host (Get-InstallManifestText -Choices $Choices -Sources $Sources)
        Write-Host ""
    }

    return Read-YesNo -Prompt "Proceed with this install?" -DefaultYes $false
}

function New-InstallChoices {
    param(
        [Parameter(Mandatory)][string]$Mode,
        [bool]$AutoStartLocal = $false,
        [bool]$AutoStartComfy = $false,
        [bool]$UseExistingInstall = $false,
        [bool]$AcceptedTerms = $false
    )

    $useCaddy = $Mode -in @("Caddy", "Both")
    $useTailscale = $Mode -in @("Tailscale", "Both")

    if ($useTailscale -and $useCaddy) {
        $AutoStartComfy = $AutoStartLocal
    }

    return [pscustomobject]@{
        Mode = $Mode
        UseCaddy = $useCaddy
        UseTailscale = $useTailscale
        AutoStartLocal = $AutoStartLocal
        AutoStartComfy = $AutoStartComfy
        UseExistingInstall = $UseExistingInstall
        AcceptedTerms = $AcceptedTerms
    }
}

function Install-ComfyUI {
    param(
        [Parameter(Mandatory)]$Sources,
        [Parameter(Mandatory)]$Choices
    )

    Write-Step -Title "Step 4 - Install ComfyUI" -Explanation "This sets up the ComfyUI app and its embedded Python runtime in your chosen folder."

    $comfyPath = Join-Path $InstallRoot "ComfyUI"
    $pythonPath = Join-Path $InstallRoot "python_embeded"

    if ($Choices.UseExistingInstall) {
        if (-not (Test-ComfyUIInstallRoot -Root $InstallRoot)) {
            throw "Existing ComfyUI install not found at $InstallRoot"
        }
        Write-Info "Using existing ComfyUI install. Skipping download."
        return
    }

    if ((Test-Path -LiteralPath $comfyPath) -and (Test-Path -LiteralPath $pythonPath)) {
        Write-Info "ComfyUI and python_embeded already exist. Skipping install."
        return
    }

    $payloadComfy = Join-Path $PayloadRoot "ComfyUI"
    $payloadPython = Join-Path $PayloadRoot "python_embeded"
    if ((Test-Path -LiteralPath $payloadComfy) -and (Test-Path -LiteralPath $payloadPython)) {
        Write-Info "Copying bundled ComfyUI payload."
        Copy-Item -LiteralPath $payloadComfy -Destination $comfyPath -Recurse -Force
        Copy-Item -LiteralPath $payloadPython -Destination $pythonPath -Recurse -Force
        return
    }

    $archiveUrl = [string]$Sources.comfyuiArchiveUrl
    if ([string]::IsNullOrWhiteSpace($archiveUrl)) {
        throw "ComfyUI source is not configured. Add payload\ComfyUI plus payload\python_embeded, or set comfyuiArchiveUrl to a .7z or .zip archive in config\sources.json."
    }

    $archiveUrlLower = $archiveUrl.ToLowerInvariant()
    if (-not ($archiveUrlLower.Contains(".zip") -or $archiveUrlLower.Contains(".7z"))) {
        throw "Only .7z and .zip ComfyUI archives are supported by default. Refusing source: $archiveUrl"
    }

    $tempRoot = Join-Path $env:TEMP ("comfyui-api-https-" + [guid]::NewGuid().ToString("N"))
    $archiveExt = if ($archiveUrlLower.Contains(".7z")) { ".7z" } else { ".zip" }
    $archivePath = Join-Path $tempRoot "comfyui$archiveExt"
    New-Directory -Path $tempRoot

    Write-Info "Downloading ComfyUI portable archive from official/configured source."
    Invoke-Download -Url $archiveUrl -OutFile $archivePath
    Write-Info "Extracting ComfyUI archive."
    Expand-InstallerArchive -ArchivePath $archivePath -DestinationPath $tempRoot

    $foundComfy = Get-ChildItem -LiteralPath $tempRoot -Directory -Recurse |
        Where-Object { $_.Name -eq "ComfyUI" } |
        Select-Object -First 1
    $foundPython = Get-ChildItem -LiteralPath $tempRoot -Directory -Recurse |
        Where-Object { $_.Name -eq "python_embeded" } |
        Select-Object -First 1

    if (-not $foundComfy -or -not $foundPython) {
        throw "The ComfyUI archive must contain ComfyUI and python_embeded folders."
    }

    $portableRoot = $foundComfy.Parent
    if ($portableRoot.FullName -eq $foundPython.Parent.FullName) {
        Write-Info "Copying full ComfyUI portable folder contents."
        Copy-Item -Path (Join-Path $portableRoot.FullName "*") -Destination $InstallRoot -Recurse -Force
    }
    else {
        Write-Info "Copying ComfyUI and python_embeded folders."
        Copy-Item -LiteralPath $foundComfy.FullName -Destination $comfyPath -Recurse -Force
        Copy-Item -LiteralPath $foundPython.FullName -Destination $pythonPath -Recurse -Force
    }
}

function Write-LauncherFiles {
    param([Parameter(Mandatory)]$Choices)

    Write-Step -Title "Step 5 - Create start scripts" -Explanation "These scripts start ComfyUI in API mode and, if selected, start the HTTPS proxy."

    $runApi = Join-Path $InstallRoot "run_api_ready.bat"
    $runApiBg = Join-Path $InstallRoot "run_api_ready_background.bat"
    $startLocal = Join-Path $InstallRoot "START_LOCAL_HTTPS.bat"
    $startTail = Join-Path $InstallRoot "START_TAILSCALE_HTTPS.bat"
    $caddyfile = Join-Path $InstallRoot "Caddyfile"

    $apiArgs = '--windows-standalone-build --listen 0.0.0.0 --port 8188 --enable-cors-header "*" --disable-metadata'

    Set-FileContentWithBackup -Path $runApi -Content @"
@echo off
cd /d "%~dp0ComfyUI"
..\python_embeded\python.exe -s main.py $apiArgs
pause
"@

    Set-FileContentWithBackup -Path $runApiBg -Content @"
@echo off
cd /d "%~dp0ComfyUI"
..\python_embeded\python.exe -s main.py $apiArgs
"@

    Set-FileContentWithBackup -Path $caddyfile -Content @"
{
    auto_https disable_redirects
}

https://localhost:8443 {
    tls internal
    reverse_proxy http://127.0.0.1:8188
}
"@

    Set-FileContentWithBackup -Path $startLocal -Content @"
@echo off
setlocal
set "ROOT=%~dp0"
if not exist "%ROOT%logs" mkdir "%ROOT%logs"

start "ComfyUI API" /min cmd /c ""%ROOT%run_api_ready_background.bat" > "%ROOT%logs\comfyui.log" 2>&1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "`$deadline=(Get-Date).AddSeconds(120); do { try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://127.0.0.1:8188 | Out-Null; exit 0 } catch { Start-Sleep -Seconds 2 } } while ((Get-Date) -lt `$deadline); exit 1"
if errorlevel 1 (
    echo ComfyUI did not start on http://127.0.0.1:8188
    pause
    exit /b 1
)

set "CADDY_EXE=%ROOT%bin\caddy.exe"
if not exist "%CADDY_EXE%" (
    for /f "delims=" %%I in ('where caddy.exe 2^>nul') do (
        set "CADDY_EXE=%%I"
        goto :found_caddy
    )
)
:found_caddy
if not exist "%CADDY_EXE%" (
    echo caddy.exe was not found.
    echo Install Caddy or re-run the installer to download it.
    pause
    exit /b 1
)
start "Caddy Local HTTPS" /min cmd /c ""%CADDY_EXE%" run --config "%ROOT%Caddyfile" > "%ROOT%logs\caddy.log" 2>&1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Sleep -Seconds 3"
start "" "https://localhost:8443"
"@

    Set-FileContentWithBackup -Path $startTail -Content @"
@echo off
setlocal
set "ROOT=%~dp0"
if not exist "%ROOT%logs" mkdir "%ROOT%logs"

start "ComfyUI API" /min cmd /c ""%ROOT%run_api_ready_background.bat" > "%ROOT%logs\comfyui.log" 2>&1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "`$deadline=(Get-Date).AddSeconds(120); do { try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://127.0.0.1:8188 | Out-Null; exit 0 } catch { Start-Sleep -Seconds 2 } } while ((Get-Date) -lt `$deadline); exit 1"
if errorlevel 1 (
    echo ComfyUI did not start on http://127.0.0.1:8188
    pause
    exit /b 1
)

tailscale serve status
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { `$serve = (tailscale serve status) -join [Environment]::NewLine; `$m = [regex]::Match(`$serve, 'https://[^\s]+'); if (`$m.Success) { `$u = `$m.Value.TrimEnd('/'); Write-Host 'Tailscale HTTPS URL:' `$u; Write-Host 'Copy and paste this URL into Autorun:' `$u } else { `$s = tailscale status --json | ConvertFrom-Json; `$d = [string]`$s.Self.DNSName; if (`$d) { `$u = 'https://' + `$d.TrimEnd('.'); Write-Host 'Tailscale HTTPS URL:' `$u; Write-Host 'Copy and paste this URL into Autorun:' `$u } else { Write-Host 'Could not detect Tailscale HTTPS URL. Run tailscale serve status.' } } } catch { Write-Host 'Could not detect Tailscale HTTPS URL. Run tailscale serve status.' }"
echo.
pause
"@

    Write-Info "Generated start scripts. Any existing .bat files were backed up with '(backup)' in the filename."
}

function Install-Caddy {
    param([Parameter(Mandatory)]$Sources)

    Write-Step -Title "Step 8 - Set up local HTTPS with Caddy" -Explanation "Caddy gives this computer a local HTTPS URL for ComfyUI: https://localhost:8443"

    $caddyExe = Join-Path $BinRoot "caddy.exe"
    if (Test-Path -LiteralPath $caddyExe) {
        Write-Info "Caddy already exists at $caddyExe. Skipping download."
    }
    elseif (Test-CommandExists -Name "caddy.exe") {
        $systemCaddy = (Get-Command "caddy.exe" -ErrorAction Stop).Source
        $caddyExe = $systemCaddy
        Write-Info "Caddy is already installed on this PC at $caddyExe. Reusing existing Caddy."
    }
    else {
        Write-Info "Downloading Caddy to $caddyExe."
        Invoke-Download -Url $Sources.caddyDownloadUrl -OutFile $caddyExe
    }

    Write-Info "Attempting to trust Caddy local certificate authority. This may require Administrator."
    try {
        & $caddyExe trust 2>&1 | Tee-Object -FilePath (Join-Path $LogRoot "caddy-trust.log") | Out-Null
        Write-Info "Caddy trust command completed."
    }
    catch {
        Write-Info "Caddy trust failed or was declined. HTTPS may show a browser warning until trusted."
    }
}

function Get-TailscaleHttpsUrl {
    if (-not (Test-CommandExists -Name "tailscale.exe")) {
        return $null
    }

    try {
        $serveStatus = (& tailscale serve status 2>$null) -join [Environment]::NewLine
        if (-not [string]::IsNullOrWhiteSpace($serveStatus)) {
            $match = [regex]::Match($serveStatus, "https://[^\s]+")
            if ($match.Success) {
                return $match.Value.TrimEnd("/")
            }
        }

        $statusJson = & tailscale status --json 2>$null
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($statusJson)) {
            return $null
        }

        $status = $statusJson | ConvertFrom-Json
        $dnsName = [string]$status.Self.DNSName
        if ([string]::IsNullOrWhiteSpace($dnsName)) {
            return $null
        }

        $dnsName = $dnsName.TrimEnd(".")
        return "https://$dnsName"
    }
    catch {
        return $null
    }
}

function Install-Tailscale {
    param([Parameter(Mandatory)]$Sources)

    Write-Step -Title "Step 9 - Set up private remote HTTPS with Tailscale" -Explanation "Tailscale lets your own devices reach ComfyUI privately without opening router ports. You need a Tailscale account; the installer will open or print the sign-in flow during setup if this PC is not already logged in."

    if (Test-CommandExists -Name "tailscale.exe") {
        Write-Info "Tailscale CLI already exists. Skipping install."
    }
    else {
        if (-not (Test-IsAdmin)) {
            throw "Tailscale installation usually requires Administrator. Re-run install.bat as Administrator or install Tailscale manually."
        }

        $msiPath = Join-Path $env:TEMP "tailscale-setup-latest-amd64.msi"
        Write-Info "Downloading Tailscale MSI."
        Invoke-Download -Url $Sources.tailscaleMsiUrl -OutFile $msiPath
        Write-Info "Installing Tailscale MSI."
        $process = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i `"$msiPath`" /quiet /norestart" -Wait -PassThru
        if ($process.ExitCode -ne 0) {
            throw "Tailscale MSI installer failed with exit code $($process.ExitCode)."
        }
    }

    if (-not (Test-CommandExists -Name "tailscale.exe")) {
        throw "tailscale.exe was not found after installation."
    }

    Write-Info "Running Tailscale login/up."
    if ([string]::IsNullOrWhiteSpace($TailscaleAuthKey)) {
        & tailscale up --hostname comfyui-box
    }
    else {
        & tailscale up --authkey $TailscaleAuthKey --hostname comfyui-box
    }

    Write-Info "Configuring Tailscale Serve."
    & tailscale serve --bg --https=443 http://127.0.0.1:8188 2>&1 |
        Tee-Object -FilePath (Join-Path $LogRoot "tailscale-serve.log") | Out-Null

    $tailscaleUrl = Get-TailscaleHttpsUrl
    if ($tailscaleUrl) {
        Write-Info "Tailscale HTTPS URL: $tailscaleUrl"
        Write-Info "Copy and paste this URL into Autorun."
    }
    else {
        Write-Info "Could not detect the Tailscale HTTPS URL automatically. Run 'tailscale status --json' or 'tailscale serve status' to confirm the machine URL."
    }
}

function Install-Models {
    Write-Step -Title "Step 6 - Download enabled models" -Explanation "The installer reads config\models.json. Only entries marked enabled=true are downloaded."

    $modelsPath = Join-Path $ConfigRoot "models.json"
    $models = @(Read-JsonFile -Path $modelsPath -DefaultValue @())
    if ($models.Count -eq 0) {
        Write-Info "No models configured."
        return
    }

    foreach ($model in $models) {
        if ($model.enabled -ne $true) {
            Write-Info "Skipping disabled model: $($model.name)"
            continue
        }
        if ([string]::IsNullOrWhiteSpace($model.url) -or [string]::IsNullOrWhiteSpace($model.destination)) {
            throw "Model entry '$($model.name)' must include url and destination."
        }

        $dest = Get-SafeDestinationPath -Root $InstallRoot -RelativePath $model.destination
        New-Directory -Path (Split-Path -Parent $dest)

        if (Test-Path -LiteralPath $dest) {
            if (-not [string]::IsNullOrWhiteSpace($model.sha256)) {
                $actual = Get-FileSha256 -Path $dest
                if ($actual -eq $model.sha256.ToLowerInvariant()) {
                    Write-Info "Model already exists and checksum matches: $($model.name)"
                    continue
                }
                Write-Info "Model exists but checksum differs. Re-downloading: $($model.name)"
            }
            else {
                Write-Info "Model already exists; no checksum provided. Skipping: $($model.name)"
                continue
            }
        }

        Invoke-Download -Url $model.url -OutFile $dest -LogName "model-downloads.log"

        if (-not [string]::IsNullOrWhiteSpace($model.sha256)) {
            $actual = Get-FileSha256 -Path $dest
            if ($actual -ne $model.sha256.ToLowerInvariant()) {
                Remove-Item -LiteralPath $dest -Force
                throw "Model checksum failed for $($model.name)."
            }
        }
        Write-Info "Installed model: $($model.name)"
    }
}

function Install-CustomNodes {
    Write-Step -Title "Step 7 - Install enabled custom nodes" -Explanation "The installer reads config\custom_nodes.json. ZIP nodes do not need Git. Git nodes only run if explicitly configured."

    $nodesPath = Join-Path $ConfigRoot "custom_nodes.json"
    $nodes = @(Read-JsonFile -Path $nodesPath -DefaultValue @())
    if ($nodes.Count -eq 0) {
        Write-Info "No custom nodes configured."
        return
    }

    foreach ($node in $nodes) {
        if ($node.enabled -ne $true) {
            Write-Info "Skipping disabled custom node: $($node.name)"
            continue
        }
        if ([string]::IsNullOrWhiteSpace($node.type) -or [string]::IsNullOrWhiteSpace($node.destination)) {
            throw "Custom node entry '$($node.name)' must include type and destination."
        }

        $dest = Get-SafeDestinationPath -Root $InstallRoot -RelativePath $node.destination
        if (Test-Path -LiteralPath $dest) {
            Write-Info "Custom node already exists. Skipping: $($node.name)"
        }
        elseif ($node.type -eq "zip") {
            if ([string]::IsNullOrWhiteSpace($node.url)) {
                throw "ZIP custom node '$($node.name)' requires url."
            }
            $tempRoot = Join-Path $env:TEMP ("custom-node-" + [guid]::NewGuid().ToString("N"))
            $extractRoot = Join-Path $tempRoot "extract"
            $zipPath = Join-Path $tempRoot "node.zip"
            New-Directory -Path $tempRoot
            New-Directory -Path $extractRoot
            Invoke-Download -Url $node.url -OutFile $zipPath
            Expand-Archive -LiteralPath $zipPath -DestinationPath $extractRoot -Force
            $dirs = Get-ChildItem -LiteralPath $extractRoot -Directory
            if ($dirs.Count -eq 1) {
                Copy-Item -LiteralPath $dirs[0].FullName -Destination $dest -Recurse -Force
            }
            else {
                New-Directory -Path $dest
                Copy-Item -Path (Join-Path $extractRoot "*") -Destination $dest -Recurse -Force
            }
            Write-Info "Installed ZIP custom node: $($node.name)"
        }
        elseif ($node.type -eq "git") {
            if (-not (Test-CommandExists -Name "git.exe")) {
                throw "Custom node '$($node.name)' requested Git, but Git is not installed. Git is never installed automatically."
            }
            if ([string]::IsNullOrWhiteSpace($node.url)) {
                throw "Git custom node '$($node.name)' requires url."
            }
            & git clone $node.url $dest
            Write-Info "Installed Git custom node: $($node.name)"
        }
        else {
            throw "Unsupported custom node type '$($node.type)' for $($node.name)."
        }

        if ($node.install_requirements -eq $true) {
            $requirements = Join-Path $dest "requirements.txt"
            if (Test-Path -LiteralPath $requirements) {
                Write-Info "Installing Python requirements for custom node: $($node.name)"
                $python = Join-Path $InstallRoot "python_embeded\python.exe"
                & $python -m pip install -r $requirements 2>&1 |
                    Tee-Object -FilePath (Join-Path $LogRoot "custom-node-requirements.log") -Append | Out-Null
            }
        }
    }
}

function Copy-BundledContent {
    Write-Step -Title "Step 7b - Copy workflows and settings" -Explanation "Bundled workflow and settings files are copied into the ComfyUI install."

    $workflowSrc = Join-Path $ConfigRoot "workflows"
    $workflowDest = Join-Path $InstallRoot "ComfyUI\user\default\workflows"
    if (Test-Path -LiteralPath $workflowSrc) {
        New-Directory -Path $workflowDest
        Get-ChildItem -LiteralPath $workflowSrc |
            Where-Object { $_.Name -ne "README.txt" } |
            Copy-Item -Destination $workflowDest -Force -ErrorAction SilentlyContinue
        Write-Info "Copied bundled workflows."
    }
    else {
        Write-Info "No bundled workflows folder found."
    }

    $settingsSrc = Join-Path $ConfigRoot "settings"
    if (Test-Path -LiteralPath $settingsSrc) {
        Get-ChildItem -LiteralPath $settingsSrc |
            Where-Object { $_.Name -ne "README.txt" } |
            Copy-Item -Destination $InstallRoot -Force -ErrorAction SilentlyContinue
        Write-Info "Copied bundled settings."
    }
    else {
        Write-Info "No bundled settings folder found."
    }
}

function New-Shortcut {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Target
    )

    $desktop = [Environment]::GetFolderPath("Desktop")
    $shortcutPath = Join-Path $desktop "$Name.lnk"
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $Target
    $shortcut.WorkingDirectory = Split-Path -Parent $Target
    $shortcut.Save()
    Write-Info "Created desktop shortcut: $Name"
}

function Register-LogonTask {
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$BatchPath
    )

    $action = New-ScheduledTaskAction -Execute "cmd.exe" -Argument "/c `"$BatchPath`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Write-Info "Created startup task: $TaskName"
}

function Configure-StartupAndShortcuts {
    param([Parameter(Mandatory)]$Choices)

    Write-Step -Title "Step 10 - Create shortcuts and startup tasks" -Explanation "Desktop shortcuts make ComfyUI easy to start later. Startup tasks are only created if you chose them."

    if ($Choices.UseCaddy) {
        New-Shortcut -Name "Start ComfyUI Local HTTPS" -Target (Join-Path $InstallRoot "START_LOCAL_HTTPS.bat")
    }
    if ($Choices.UseTailscale) {
        New-Shortcut -Name "Start ComfyUI Tailscale HTTPS" -Target (Join-Path $InstallRoot "START_TAILSCALE_HTTPS.bat")
    }
    if (-not $Choices.UseCaddy -and -not $Choices.UseTailscale) {
        New-Shortcut -Name "Start ComfyUI API" -Target (Join-Path $InstallRoot "run_api_ready.bat")
    }

    if ($Choices.AutoStartLocal) {
        Register-LogonTask -TaskName "ComfyUI API HTTPS - Local HTTPS" -BatchPath (Join-Path $InstallRoot "START_LOCAL_HTTPS.bat")
    }
    elseif ($Choices.AutoStartComfy) {
        Register-LogonTask -TaskName "ComfyUI API HTTPS - API Server" -BatchPath (Join-Path $InstallRoot "run_api_ready_background.bat")
    }
    else {
        Write-Info "No startup task requested."
    }
}

function Start-And-Test {
    param([Parameter(Mandatory)]$Choices)

    Write-Step -Title "Step 11 - Start and test" -Explanation "The installer starts ComfyUI and checks that it responds before showing the final URLs."

    if ($Choices.UseCaddy) {
        Write-Info "Starting local HTTPS script for health check."
        Start-Process -FilePath (Join-Path $InstallRoot "START_LOCAL_HTTPS.bat")
    }
    else {
        Write-Info "Starting ComfyUI API server for health check."
        Start-Process -FilePath (Join-Path $InstallRoot "run_api_ready_background.bat") -WindowStyle Minimized
    }

    if (Wait-HttpReady -Url "http://127.0.0.1:8188" -TimeoutSeconds 180) {
        Write-Info "ComfyUI responded at http://127.0.0.1:8188"
    }
    else {
        throw "ComfyUI did not respond at http://127.0.0.1:8188"
    }

    if ($Choices.UseCaddy) {
        if (Wait-TcpPortReady -HostName "127.0.0.1" -Port 8443 -TimeoutSeconds 60) {
            Write-Info "Caddy responded at https://localhost:8443"
        }
        else {
            Write-Info "Caddy did not respond at https://localhost:8443. Check logs\caddy.log."
        }
    }

    if ($Choices.UseTailscale) {
        Write-Info "Tailscale Serve status:"
        & tailscale serve status 2>&1 | Tee-Object -FilePath (Join-Path $LogRoot "tailscale-serve-status.log") | Out-Host
        $tailscaleUrl = Get-TailscaleHttpsUrl
        if ($tailscaleUrl) {
            Write-Info "Testing Tailscale HTTPS URL: $tailscaleUrl"
            if (Wait-HttpReady -Url $tailscaleUrl -TimeoutSeconds 60) {
                Write-Info "Tailscale HTTPS responded at $tailscaleUrl"
            }
            else {
                Write-Info "Tailscale HTTPS did not respond from this PC within 60 seconds."
                Write-Info "This URL is tailnet-only. Test it from a device signed into the same Tailscale account, and confirm ComfyUI is still running."
            }
        }
        else {
            Write-Info "Could not detect Tailscale HTTPS URL from tailscale serve status."
        }
    }
}

function Save-State {
    param([Parameter(Mandatory)]$Choices)

    $state = [pscustomobject]@{
        installedAt = (Get-Date).ToString("o")
        installRoot = $InstallRoot
        mode = $Choices.Mode
        localApiUrl = "http://127.0.0.1:8188"
        localHttpsUrl = if ($Choices.UseCaddy) { "https://localhost:8443" } else { $null }
        tailscaleServe = [bool]$Choices.UseTailscale
        autoStartLocal = [bool]$Choices.AutoStartLocal
        autoStartComfy = [bool]$Choices.AutoStartComfy
        useExistingInstall = [bool]$Choices.UseExistingInstall
        acceptedTerms = [bool]$Choices.AcceptedTerms
        acceptedTermsAt = if ($Choices.AcceptedTerms) { (Get-Date).ToString("o") } else { $null }
    }
    $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $StatePath -Encoding UTF8
}

function Get-FinalSummaryText {
    param([Parameter(Mandatory)]$Choices)

    $lines = [System.Collections.Generic.List[string]]::new()
    $add = { param($t) $lines.Add($t) }

    & $add "ComfyUI is ready."
    & $add ""
    & $add "Install folder: $InstallRoot"
    & $add "Local API: http://127.0.0.1:8188"
    if ($Choices.UseCaddy) {
        & $add "Local HTTPS: https://localhost:8443"
        & $add ""
        & $add "Autorun local HTTPS:"
        & $add "  If Autorun runs on this same PC, copy and paste this URL into Autorun:"
        & $add "  https://localhost:8443"
    }
    if ($Choices.UseTailscale) {
        $tailscaleUrl = Get-TailscaleHttpsUrl
        if ($tailscaleUrl) {
            & $add "Tailscale HTTPS: $tailscaleUrl"
            & $add ""
            & $add "Autorun Tailscale HTTPS:"
            & $add "  Copy and paste this Tailscale HTTPS URL into Autorun:"
            & $add "  $tailscaleUrl"
        }
        else {
            & $add "Tailscale HTTPS: could not detect automatically"
            & $add ""
            & $add "Autorun Tailscale HTTPS:"
            & $add "  Run 'tailscale serve status' and copy the https://<machine>.<tailnet>.ts.net URL into Autorun."
        }
    }
    & $add ""
    & $add "Start scripts:"
    & $add "  $InstallRoot\run_api_ready.bat"
    & $add "  $InstallRoot\START_LOCAL_HTTPS.bat"
    & $add "  $InstallRoot\START_TAILSCALE_HTTPS.bat"
    & $add ""
    & $add "Any replaced .bat files were backed up as name (backup).bat in the same folder."
    & $add "Logs: $LogRoot"

    return ($lines -join [Environment]::NewLine)
}

function Show-FinalSummary {
    param([Parameter(Mandatory)]$Choices)

    Write-Section "Done - ComfyUI is ready"
    if ($script:UseConsoleUi) {
        Write-Host (Get-FinalSummaryText -Choices $Choices)
    }
}

function Select-InstallerOperation {
    Write-Step -Title "Choose action" -Explanation "Choose whether to install or uninstall the ComfyUI API + HTTPS setup."
    Write-Host "1. Install"
    Write-Host "2. Uninstall"
    Write-Host ""

    while ($true) {
        $choice = Read-Host "Choose 1 or 2"
        switch ($choice.Trim()) {
            "1" { return "Install" }
            "2" { return "Uninstall" }
            default { Write-Host "Please choose 1 or 2." -ForegroundColor Yellow }
        }
    }
}

function Select-UninstallLocation {
    Write-Step -Title "Uninstall - Choose folder" -Explanation "Enter the folder where the ComfyUI API + HTTPS setup was installed."

    while ($true) {
        $folder = Read-Host "Enter uninstall target folder (press Enter for default: $script:DefaultInstallRoot)"
        if ([string]::IsNullOrWhiteSpace($folder)) {
            $folder = $script:DefaultInstallRoot
        }

        if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
            Write-Host "Folder does not exist: $folder" -ForegroundColor Yellow
            continue
        }

        Initialize-InstallPaths -Root $folder
        return
    }
}

function Select-UninstallItems {
    $items = @(Get-UninstallItems)

    Write-Step -Title "Uninstall - Select items" -Explanation "Review the checklist. Default-selected items are marked with Y."
    for ($i = 0; $i -lt $items.Count; $i++) {
        $default = if ($items[$i].Default) { "Y" } else { "N" }
        Write-Host ("{0}. [{1}] {2}" -f ($i + 1), $default, $items[$i].Label)
    }
    Write-Host ""
    Write-Host "Press Enter to use defaults, or type numbers to remove separated by commas, e.g. 1,2,5"
    $answer = Read-Host "Selection"

    if ([string]::IsNullOrWhiteSpace($answer)) {
        return @($items | Where-Object { $_.Default })
    }

    $selected = @()
    foreach ($part in $answer.Split(",")) {
        $n = 0
        if ([int]::TryParse($part.Trim(), [ref]$n) -and $n -ge 1 -and $n -le $items.Count) {
            $selected += $items[$n - 1]
        }
    }

    return @($selected | Select-Object -Unique)
}

function Start-ConsoleUninstaller {
    try {
        Select-UninstallLocation
        $items = Select-UninstallItems

        if ($items.Count -eq 0) {
            Write-Info "Uninstall cancelled. No items selected."
            return
        }

        Write-Step -Title "Uninstall review" -Explanation "Review selected uninstall actions before continuing to the EULA."
        Write-Host (Get-UninstallPlanText -Items $items)
        Write-Host ""

        if (-not (Accept-InstallerTerms)) {
            Write-Info "Uninstall cancelled. Terms were not accepted."
            return
        }

        Invoke-ComfyUIUninstallPipeline -Items $items
        Write-Host (Get-UninstallSummaryText)
    }
    catch {
        Write-Host ""
        Write-Host "Uninstall failed:" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
        Write-InstallLog "ERROR: $($_.Exception.Message)"
        Write-Host ""
        Write-Host "Log file:"
        Write-Host "  $InstallLog"
        exit 1
    }
}

function Read-InstallState {
    if (-not (Test-Path -LiteralPath $StatePath)) {
        return $null
    }

    try {
        return Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Info "Could not read installer-state.json. Continuing with detected files only."
        return $null
    }
}

function Get-UninstallItems {
    $state = Read-InstallState
    $desktop = [Environment]::GetFolderPath("Desktop")

    $items = @(
        [pscustomobject]@{
            Id = "StartupTasks"
            Label = "Windows startup tasks"
            Detail = "Remove scheduled tasks named 'ComfyUI API HTTPS - Local HTTPS' and 'ComfyUI API HTTPS - API Server'."
            Default = $true
        },
        [pscustomobject]@{
            Id = "DesktopShortcuts"
            Label = "Desktop shortcuts"
            Detail = "Remove desktop shortcuts named 'Start ComfyUI Local HTTPS', 'Start ComfyUI Tailscale HTTPS', and 'Start ComfyUI API'."
            Default = $true
        },
        [pscustomobject]@{
            Id = "TailscaleServe"
            Label = "Tailscale Serve config"
            Detail = "Run 'tailscale serve reset' to remove the HTTPS proxy created for ComfyUI. This does not uninstall Tailscale or remove your Tailscale account/device."
            Default = [bool]($state -and $state.tailscaleServe)
        },
        [pscustomobject]@{
            Id = "Caddy"
            Label = "Caddy files"
            Detail = "Remove this install's Caddyfile and bundled bin\caddy.exe if present. This does not uninstall a system-wide Caddy already installed elsewhere."
            Default = (Test-Path -LiteralPath (Join-Path $BinRoot "caddy.exe")) -or (Test-Path -LiteralPath (Join-Path $InstallRoot "Caddyfile"))
        },
        [pscustomobject]@{
            Id = "Launchers"
            Label = "Generated launcher scripts"
            Detail = "Remove run_api_ready.bat, run_api_ready_background.bat, START_LOCAL_HTTPS.bat, and START_TAILSCALE_HTTPS.bat from the target folder."
            Default = $true
        },
        [pscustomobject]@{
            Id = "InstallerState"
            Label = "Installer state"
            Detail = "Remove installer-state.json from the target folder."
            Default = (Test-Path -LiteralPath $StatePath)
        },
        [pscustomobject]@{
            Id = "Logs"
            Label = "Logs"
            Detail = "Remove the logs folder for this install."
            Default = $false
        },
        [pscustomobject]@{
            Id = "ComfyUIFolder"
            Label = "Whole ComfyUI install folder (destructive)"
            Detail = "Delete the entire target folder, including ComfyUI, python_embeded, models, custom nodes, workflows, logs, and any files inside it."
            Default = $false
        }
    )

    return $items
}

function Get-UninstallPlanText {
    param([array]$Items)

    $lines = [System.Collections.Generic.List[string]]::new()
    $add = { param($t) $lines.Add($t) }

    & $add "Uninstall target folder: $InstallRoot"
    & $add ""
    & $add "Selected uninstall actions:"
    foreach ($item in $Items) {
        & $add "  - $($item.Label)"
        if (-not [string]::IsNullOrWhiteSpace($item.Detail)) {
            & $add "    $($item.Detail)"
        }
    }
    & $add ""
    & $add "Items not selected will be left in place."
    & $add ""
    & $add "Important:"
    & $add "  - This removes files/tasks created by this installer where possible."
    & $add "  - Third-party apps may have their own uninstallers and account settings."
    & $add "  - Tailscale itself is not uninstalled; only Tailscale Serve is reset if selected."
    & $add "  - A system-wide Caddy install is not uninstalled."
    & $add "  - Removing the whole ComfyUI folder is destructive and should only be selected if you want that folder deleted."

    return ($lines -join [Environment]::NewLine)
}

function Remove-PathIfExists {
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$Recurse
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Info "Not found, skipping: $Path"
        return
    }

    if ($Recurse) {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
    else {
        Remove-Item -LiteralPath $Path -Force
    }
    Write-Info "Removed: $Path"
}

function Invoke-ComfyUIUninstallPipeline {
    param([Parameter(Mandatory)][array]$Items)

    Write-Step -Title "Uninstall - Remove selected items" -Explanation "The installer will attempt each selected removal action and log the result."

    $selectedIds = @($Items | ForEach-Object { $_.Id })
    $desktop = [Environment]::GetFolderPath("Desktop")

    if ($selectedIds -contains "StartupTasks") {
        foreach ($taskName in @("ComfyUI API HTTPS - Local HTTPS", "ComfyUI API HTTPS - API Server")) {
            try {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
                Write-Info "Removed startup task: $taskName"
            }
            catch {
                Write-Info "Startup task not found or could not be removed: $taskName"
            }
        }
    }

    if ($selectedIds -contains "DesktopShortcuts") {
        foreach ($shortcut in @(
            "Start ComfyUI Local HTTPS.lnk",
            "Start ComfyUI Tailscale HTTPS.lnk",
            "Start ComfyUI API.lnk"
        )) {
            Remove-PathIfExists -Path (Join-Path $desktop $shortcut)
        }
    }

    if ($selectedIds -contains "TailscaleServe") {
        if (Test-CommandExists -Name "tailscale.exe") {
            try {
                & tailscale serve reset 2>&1 | Tee-Object -FilePath (Join-Path $LogRoot "tailscale-serve-uninstall.log") | Out-Null
                Write-Info "Attempted to reset Tailscale Serve."
            }
            catch {
                Write-Info "Could not reset Tailscale Serve: $($_.Exception.Message)"
            }
        }
        else {
            Write-Info "tailscale.exe not found. Skipping Tailscale Serve reset."
        }
    }

    if ($selectedIds -contains "Caddy") {
        Remove-PathIfExists -Path (Join-Path $InstallRoot "Caddyfile")
        Remove-PathIfExists -Path (Join-Path $BinRoot "caddy.exe")
    }

    if ($selectedIds -contains "Launchers") {
        foreach ($file in @(
            "run_api_ready.bat",
            "run_api_ready_background.bat",
            "START_LOCAL_HTTPS.bat",
            "START_TAILSCALE_HTTPS.bat"
        )) {
            Remove-PathIfExists -Path (Join-Path $InstallRoot $file)
        }
    }

    if ($selectedIds -contains "InstallerState") {
        Remove-PathIfExists -Path $StatePath
    }

    if ($selectedIds -contains "Logs") {
        Remove-PathIfExists -Path $LogRoot -Recurse
    }

    if ($selectedIds -contains "ComfyUIFolder") {
        Write-Info "Removing full install folder: $InstallRoot"
        Remove-PathIfExists -Path $InstallRoot -Recurse
    }
}

function Get-UninstallSummaryText {
    $lines = [System.Collections.Generic.List[string]]::new()
    $add = { param($t) $lines.Add($t) }

    & $add "Uninstall actions finished."
    & $add ""
    & $add "Target folder: $InstallRoot"
    & $add "Log folder: $LogRoot"
    & $add ""
    & $add "Some third-party software may need separate cleanup:"
    & $add "  - Tailscale account/device settings"
    & $add "  - Tailscale application uninstall"
    & $add "  - Any models or custom nodes you chose to keep"

    return ($lines -join [Environment]::NewLine)
}

function Invoke-ComfyUIInstallPipeline {
    param(
        [Parameter(Mandatory)]$Choices,
        [Parameter(Mandatory)]$Sources
    )

    Install-ComfyUI -Sources $Sources -Choices $Choices
    Write-LauncherFiles -Choices $Choices
    Install-Models
    Install-CustomNodes
    Copy-BundledContent

    if ($Choices.UseCaddy) {
        Install-Caddy -Sources $Sources
    }
    if ($Choices.UseTailscale) {
        Install-Tailscale -Sources $Sources
    }

    Configure-StartupAndShortcuts -Choices $Choices
    Save-State -Choices $Choices
    Start-And-Test -Choices $Choices
}

function Start-ConsoleInstaller {
    try {
        Write-Welcome
        $operation = Select-InstallerOperation
        if ($operation -eq "Uninstall") {
            Start-ConsoleUninstaller
            return
        }

        Write-Info "Installer started."

        $sources = Get-ConfigSources
        $choices = Get-InstallChoices

        if (-not (Show-InstallManifest -Choices $choices -Sources $sources)) {
            Write-Info "Install cancelled before making changes."
            return
        }

        if (-not (Accept-InstallerTerms)) {
            Write-Info "Install cancelled. Terms were not accepted."
            return
        }

        $choices = New-InstallChoices -Mode $choices.Mode -AutoStartLocal $choices.AutoStartLocal -AutoStartComfy $choices.AutoStartComfy -UseExistingInstall $choices.UseExistingInstall -AcceptedTerms $true

        Invoke-ComfyUIInstallPipeline -Choices $choices -Sources $sources
        Show-FinalSummary -Choices $choices
    }
    catch {
        Write-Host ""
        Write-Host "Install failed:" -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
        Write-InstallLog "ERROR: $($_.Exception.Message)"
        Write-Host ""
        Write-Host "Log file:"
        Write-Host "  $InstallLog"
        exit 1
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($Console) {
        Start-ConsoleInstaller
    }
    else {
        & (Join-Path $ScriptRoot "install-gui.ps1")
    }
}
