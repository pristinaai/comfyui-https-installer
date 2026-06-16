#requires -Version 5.1

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $ScriptRoot "install-comfyui-api-https.ps1")

$script:UseConsoleUi = $false

$sources = Get-ConfigSources
$branding = Get-BrandingConfig
$script:wizardStep = 0
$script:operation = "Install"
$script:selectedMode = "Tailscale"
$script:autoStart = $false
$script:useExistingInstall = $false
$script:installPath = $script:DefaultInstallRoot
$script:choices = $null
$script:acceptedTerms = $false
$script:uninstallItems = @()

function Update-InstallPathControls {
    if ($null -eq $script:lblInstallHint) {
        return
    }

    if ($script:radioFresh.Checked) {
        $script:lblInstallHint.Text = "Choose where to install ComfyUI. The installer will create this folder if needed."
    }
    else {
        $script:lblInstallHint.Text = "Folder must contain ComfyUI\main.py and python_embeded\python.exe"
    }
}

function Test-AndSetInstallPath {
    $path = $script:txtInstallPath.Text.Trim()

    if ($script:operation -eq "Uninstall") {
        if ([string]::IsNullOrWhiteSpace($path)) {
            [System.Windows.Forms.MessageBox]::Show(
                "Choose the folder to uninstall from first.",
                "Folder required",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return $false
        }
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            [System.Windows.Forms.MessageBox]::Show(
                "Folder does not exist: $path",
                "Invalid folder",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return $false
        }

        Initialize-InstallPaths -Root $path
        $script:installPath = $script:InstallRoot
        $script:txtInstallPath.Text = $script:InstallRoot
        return $true
    }

    if ($script:radioFresh.Checked) {
        try {
            $resolved = Resolve-FreshInstallRoot -SelectedPath $path
            Initialize-InstallPaths -Root $resolved
            $script:useExistingInstall = $false
            $script:installPath = $script:InstallRoot
            $script:txtInstallPath.Text = $script:InstallRoot
            return $true
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show(
                $_.Exception.Message,
                "Invalid install folder",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return $false
        }
    }

    if ([string]::IsNullOrWhiteSpace($path)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Choose your existing ComfyUI folder first.",
            "Folder required",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return $false
    }

    try {
        $resolved = Resolve-ComfyUIInstallRoot -SelectedPath $path
        Initialize-InstallPaths -Root $resolved
        $script:useExistingInstall = $true
        $script:installPath = $script:InstallRoot
        $script:txtInstallPath.Text = $script:InstallRoot
        return $true
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message,
            "Invalid ComfyUI folder",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return $false
    }
}

function New-Label {
    param(
        [System.Windows.Forms.Control]$Parent,
        [string]$Text,
        [int]$X,
        [int]$Y,
        [int]$W = 520,
        [int]$H = 24,
        [System.Drawing.Font]$Font = $null
    )
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.Location = New-Object System.Drawing.Point($X, $Y)
    $label.Size = New-Object System.Drawing.Size($W, $H)
    $label.AutoSize = $false
    if ($Font) { $label.Font = $Font }
    $Parent.Controls.Add($label) | Out-Null
    return $label
}

function New-MultilineText {
    param(
        [System.Windows.Forms.Control]$Parent,
        [string]$Text,
        [int]$X,
        [int]$Y,
        [int]$W,
        [int]$H,
        [bool]$ReadOnly = $true
    )
    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true
    $box.ReadOnly = $ReadOnly
    $box.ScrollBars = "Vertical"
    $box.Text = $Text
    $box.Location = New-Object System.Drawing.Point($X, $Y)
    $box.Size = New-Object System.Drawing.Size($W, $H)
    $box.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $box.BorderStyle = "FixedSingle"
    $Parent.Controls.Add($box) | Out-Null
    return $box
}

function Add-PanelImage {
    param(
        [System.Windows.Forms.Control]$Parent,
        [string]$RelativePath,
        [int]$X,
        [int]$Y,
        [int]$W,
        [int]$H
    )

    $imagePath = Get-InstallerAssetPath -RelativePath $RelativePath
    if (-not $imagePath) {
        return $null
    }

    $picture = New-Object System.Windows.Forms.PictureBox
    $picture.Location = New-Object System.Drawing.Point($X, $Y)
    $picture.Size = New-Object System.Drawing.Size($W, $H)
    $picture.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picture.Image = [System.Drawing.Image]::FromFile($imagePath)
    $Parent.Controls.Add($picture) | Out-Null
    return $picture
}

function Add-BrandingLink {
    param(
        [System.Windows.Forms.Form]$ParentForm,
        [string]$Text,
        [string]$Url,
        [int]$X,
        [int]$Y
    )

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return $null
    }

    $link = New-Object System.Windows.Forms.LinkLabel
    $link.Text = $Text
    $link.AutoSize = $true
    $link.Location = New-Object System.Drawing.Point($X, $Y)
    $link.LinkColor = [System.Drawing.Color]::FromArgb(0, 102, 204)
    $link.Tag = $Url
    $link.Add_LinkClicked({
        param($sender, $e)
        $e.LinkVisited = $true
        Start-Process $sender.Tag
    })
    $ParentForm.Controls.Add($link) | Out-Null
    return $link
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "ComfyUI API + HTTPS Installer"
$form.Size = New-Object System.Drawing.Size(620, 560)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)

$headerPanel = New-Object System.Windows.Forms.Panel
$headerPanel.Location = New-Object System.Drawing.Point(0, 0)
$headerPanel.Size = New-Object System.Drawing.Size(620, 68)
$headerPanel.BackColor = [System.Drawing.Color]::Black
$form.Controls.Add($headerPanel) | Out-Null

$picLogo = New-Object System.Windows.Forms.PictureBox
$picLogo.Location = New-Object System.Drawing.Point(20, 10)
$picLogo.Size = New-Object System.Drawing.Size(48, 48)
$picLogo.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$picLogo.BackColor = [System.Drawing.Color]::Black
$logoPath = Get-InstallerAssetPath -RelativePath $branding.logo
if ($logoPath) {
    $picLogo.Image = [System.Drawing.Image]::FromFile($logoPath)
}
$headerPanel.Controls.Add($picLogo) | Out-Null

$header = New-Object System.Windows.Forms.Label
$header.Location = New-Object System.Drawing.Point(76, 12)
$header.Size = New-Object System.Drawing.Size(504, 28)
$header.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$header.ForeColor = [System.Drawing.Color]::White
$header.BackColor = [System.Drawing.Color]::Black
$header.Text = "ComfyUI API + HTTPS Installer"
$headerPanel.Controls.Add($header) | Out-Null

$stepLabel = New-Object System.Windows.Forms.Label
$stepLabel.Location = New-Object System.Drawing.Point(20, 72)
$stepLabel.Size = New-Object System.Drawing.Size(560, 20)
$stepLabel.ForeColor = [System.Drawing.Color]::FromArgb(80, 80, 80)
$form.Controls.Add($stepLabel) | Out-Null

$contentPanel = New-Object System.Windows.Forms.Panel
$contentPanel.Location = New-Object System.Drawing.Point(20, 96)
$contentPanel.Size = New-Object System.Drawing.Size(560, 344)
$contentPanel.BorderStyle = "FixedSingle"
$form.Controls.Add($contentPanel) | Out-Null

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Location = New-Object System.Drawing.Point(20, 448)
$statusLabel.Size = New-Object System.Drawing.Size(560, 20)
$statusLabel.ForeColor = [System.Drawing.Color]::FromArgb(60, 60, 60)
$form.Controls.Add($statusLabel) | Out-Null

$btnBack = New-Object System.Windows.Forms.Button
$btnBack.Text = "< Back"
$btnBack.Location = New-Object System.Drawing.Point(300, 476)
$btnBack.Size = New-Object System.Drawing.Size(90, 30)
$form.Controls.Add($btnBack) | Out-Null

$btnNext = New-Object System.Windows.Forms.Button
$btnNext.Text = "Next >"
$btnNext.Location = New-Object System.Drawing.Point(400, 476)
$btnNext.Size = New-Object System.Drawing.Size(90, 30)
$form.Controls.Add($btnNext) | Out-Null

$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "Cancel"
$btnCancel.Location = New-Object System.Drawing.Point(490, 476)
$btnCancel.Size = New-Object System.Drawing.Size(90, 30)
$form.Controls.Add($btnCancel) | Out-Null

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = "Close"
$btnClose.Location = New-Object System.Drawing.Point(490, 476)
$btnClose.Size = New-Object System.Drawing.Size(90, 30)
$btnClose.Visible = $false
$form.Controls.Add($btnClose) | Out-Null

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(20, 478)
$progressBar.Size = New-Object System.Drawing.Size(260, 22)
$progressBar.Style = "Continuous"
$progressBar.Minimum = 0
$progressBar.Maximum = 100
$progressBar.Value = 0
$progressBar.Visible = $false
$form.Controls.Add($progressBar) | Out-Null

$lnkSupport = Add-BrandingLink -ParentForm $form -Text $branding.supportLabel -Url $branding.supportUrl -X 20 -Y 426
$lnkContact = Add-BrandingLink -ParentForm $form -Text $branding.contactLabel -Url $branding.contactUrl -X 140 -Y 426

$script:GuiLogBox = $null
$script:GuiStepSink = {
    param($Title, $Explanation)
    $statusLabel.Text = $Title
    [System.Windows.Forms.Application]::DoEvents()
}
$script:GuiLogSink = {
    param($Message)
    if ($null -eq $script:GuiLogBox) { return }
    if ($script:GuiLogBox.InvokeRequired) {
        $script:GuiLogBox.Invoke([Action]{
            $script:GuiLogBox.AppendText("$Message`r`n")
        }) | Out-Null
    }
    else {
        $script:GuiLogBox.AppendText("$Message`r`n")
    }
    [System.Windows.Forms.Application]::DoEvents()
}
$script:GuiProgressSink = {
    param($Percent, $Message)

    if ($progressBar.InvokeRequired) {
        $progressBar.Invoke([Action]{
            if ($Percent -ge 0) {
                $progressBar.Style = "Continuous"
                $progressBar.Value = [Math]::Max(0, [Math]::Min(100, [int]$Percent))
            }
            else {
                $progressBar.Style = "Marquee"
                $progressBar.MarqueeAnimationSpeed = 30
            }
            if (-not [string]::IsNullOrWhiteSpace($Message)) {
                $statusLabel.Text = $Message
            }
        }) | Out-Null
    }
    else {
        if ($Percent -ge 0) {
            $progressBar.Style = "Continuous"
            $progressBar.Value = [Math]::Max(0, [Math]::Min(100, [int]$Percent))
        }
        else {
            $progressBar.Style = "Marquee"
            $progressBar.MarqueeAnimationSpeed = 30
        }
        if (-not [string]::IsNullOrWhiteSpace($Message)) {
            $statusLabel.Text = $Message
        }
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Clear-ContentPanel {
    $contentPanel.Controls.Clear()
    $script:GuiLogBox = $null
}

function Get-ModeFromRadio {
    if ($script:radioCaddy.Checked) { return "Caddy" }
    if ($script:radioTailscale.Checked) { return "Tailscale" }
    if ($script:radioBoth.Checked) { return "Both" }
    return "None"
}

function Get-SelectedUninstallItems {
    $items = @()
    if ($null -eq $script:uninstallChecklist) {
        return $items
    }

    foreach ($checkedItem in $script:uninstallChecklist.CheckedItems) {
        $items += $checkedItem
    }
    return $items
}

function Show-WizardPage {
    Clear-ContentPanel

    switch ($script:wizardStep) {
        0 {
            $stepLabel.Text = "Choose what you want to do"
            $btnBack.Enabled = $false
            $btnNext.Text = "Next >"
            $btnNext.Visible = $true
            $btnCancel.Visible = $true
            $btnClose.Visible = $false
            $progressBar.Visible = $false

            $text = @"
This tool can install or uninstall the ComfyUI API + HTTPS setup.

Install:
  Set up ComfyUI API mode, optional Caddy HTTPS, optional Tailscale HTTPS,
  start scripts, shortcuts, startup tasks, models, and custom nodes.

Uninstall:
  Choose a folder and select which installer-created items to remove.
  You will see a checklist before anything is removed.

You must review and accept the EULA before install or uninstall actions run.
"@
            $contentY = 12
            $contentHeight = 210
            $welcomeImage = Add-PanelImage -Parent $contentPanel -RelativePath $branding.welcomeImage -X 12 -Y $contentY -W 530 -H 110
            if ($welcomeImage) {
                $contentY += 118
            }
            New-MultilineText -Parent $contentPanel -Text $text -X 12 -Y $contentY -W 530 -H $contentHeight | Out-Null

            $script:radioInstall = New-Object System.Windows.Forms.RadioButton
            $radioInstall.Text = "Install"
            $radioInstall.Location = New-Object System.Drawing.Point(24, 288)
            $radioInstall.Size = New-Object System.Drawing.Size(220, 24)
            $radioInstall.Checked = ($script:operation -eq "Install")
            $contentPanel.Controls.Add($radioInstall) | Out-Null

            $script:radioUninstall = New-Object System.Windows.Forms.RadioButton
            $radioUninstall.Text = "Uninstall"
            $radioUninstall.Location = New-Object System.Drawing.Point(24, 316)
            $radioUninstall.Size = New-Object System.Drawing.Size(220, 24)
            $radioUninstall.Checked = ($script:operation -eq "Uninstall")
            $contentPanel.Controls.Add($radioUninstall) | Out-Null
        }
        1 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstall - Choose folder"
                $btnBack.Enabled = $true
                $btnNext.Text = "Next >"

                New-Label -Parent $contentPanel -Text "Choose the ComfyUI API + HTTPS folder to uninstall from." -X 12 -Y 12 -W 530 -H 20 | Out-Null
                New-Label -Parent $contentPanel -Text "The next screen shows a checklist. Nothing is removed until after the EULA and confirmation." -X 12 -Y 36 -W 530 -H 36 | Out-Null

                New-Label -Parent $contentPanel -Text "Target folder:" -X 12 -Y 86 -W 530 -H 20 | Out-Null

                $script:txtInstallPath = New-Object System.Windows.Forms.TextBox
                $txtInstallPath.Location = New-Object System.Drawing.Point(24, 112)
                $txtInstallPath.Size = New-Object System.Drawing.Size(400, 24)
                $txtInstallPath.Text = $script:installPath
                $contentPanel.Controls.Add($txtInstallPath) | Out-Null

                $script:btnBrowse = New-Object System.Windows.Forms.Button
                $btnBrowse.Text = "Browse..."
                $btnBrowse.Location = New-Object System.Drawing.Point(432, 110)
                $btnBrowse.Size = New-Object System.Drawing.Size(90, 28)
                $contentPanel.Controls.Add($btnBrowse) | Out-Null

                $btnBrowse.Add_Click({
                    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
                    $dialog.Description = "Select the ComfyUI API + HTTPS folder to uninstall from"
                    if (-not [string]::IsNullOrWhiteSpace($script:txtInstallPath.Text)) {
                        $dialog.SelectedPath = $script:txtInstallPath.Text
                    }
                    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                        $script:txtInstallPath.Text = $dialog.SelectedPath
                        $script:installPath = $dialog.SelectedPath
                    }
                }) | Out-Null

                New-Label -Parent $contentPanel -Text "Tip: this is usually the folder containing run_api_ready.bat, START_LOCAL_HTTPS.bat, logs, and installer-state.json." -X 12 -Y 154 -W 530 -H 42 | Out-Null
                return
            }

            $stepLabel.Text = "Step 2 of 6 - Choose install folder"
            $btnBack.Enabled = $true
            $btnNext.Text = "Next >"

            New-Label -Parent $contentPanel -Text "Choose a folder for a fresh install, or point to an existing ComfyUI portable folder." -X 12 -Y 12 -W 530 -H 20 | Out-Null
            New-Label -Parent $contentPanel -Text "Existing installs stay where they are. The installer adds API/HTTPS scripts and backs up any .bat files it changes." -X 12 -Y 36 -W 530 -H 36 | Out-Null

            $script:radioFresh = New-Object System.Windows.Forms.RadioButton
            $radioFresh.Text = "Fresh install"
            $radioFresh.Location = New-Object System.Drawing.Point(24, 82)
            $radioFresh.Size = New-Object System.Drawing.Size(500, 24)
            $radioFresh.Checked = -not $script:useExistingInstall
            $contentPanel.Controls.Add($radioFresh) | Out-Null

            $script:radioExisting = New-Object System.Windows.Forms.RadioButton
            $radioExisting.Text = "Use my existing ComfyUI folder"
            $radioExisting.Location = New-Object System.Drawing.Point(24, 110)
            $radioExisting.Size = New-Object System.Drawing.Size(500, 24)
            $radioExisting.Checked = $script:useExistingInstall
            $contentPanel.Controls.Add($radioExisting) | Out-Null

            New-Label -Parent $contentPanel -Text "Install folder:" -X 12 -Y 148 -W 530 -H 20 | Out-Null

            $script:txtInstallPath = New-Object System.Windows.Forms.TextBox
            $txtInstallPath.Location = New-Object System.Drawing.Point(24, 172)
            $txtInstallPath.Size = New-Object System.Drawing.Size(400, 24)
            $txtInstallPath.Text = $script:installPath
            $contentPanel.Controls.Add($txtInstallPath) | Out-Null

            $script:btnBrowse = New-Object System.Windows.Forms.Button
            $btnBrowse.Text = "Browse..."
            $btnBrowse.Location = New-Object System.Drawing.Point(432, 170)
            $btnBrowse.Size = New-Object System.Drawing.Size(90, 28)
            $contentPanel.Controls.Add($btnBrowse) | Out-Null

            $script:lblInstallHint = New-Label -Parent $contentPanel -Text "" -X 12 -Y 206 -W 530 -H 40

            $browseHandler = {
                $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
                if ($script:radioExisting.Checked) {
                    $dialog.Description = "Select your existing ComfyUI portable folder"
                }
                else {
                    $dialog.Description = "Select the folder for your fresh ComfyUI install"
                }
                if (-not [string]::IsNullOrWhiteSpace($script:txtInstallPath.Text)) {
                    $dialog.SelectedPath = $script:txtInstallPath.Text
                }
                if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                    $script:txtInstallPath.Text = $dialog.SelectedPath
                    $script:installPath = $dialog.SelectedPath
                }
            }
            $btnBrowse.Add_Click($browseHandler) | Out-Null
            $radioFresh.Add_CheckedChanged({
                if ($script:radioFresh.Checked -and [string]::IsNullOrWhiteSpace($script:txtInstallPath.Text)) {
                    $script:txtInstallPath.Text = $script:DefaultInstallRoot
                }
                Update-InstallPathControls
            }) | Out-Null
            $radioExisting.Add_CheckedChanged({ Update-InstallPathControls }) | Out-Null
            Update-InstallPathControls
        }
        2 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstall - Select items to remove"
                $btnBack.Enabled = $true
                $btnNext.Text = "Next >"
                $statusLabel.Text = "Check only the items you want the uninstaller to remove."

                New-Label -Parent $contentPanel -Text "Select exactly what should be removed. Unchecked items are left in place." -X 12 -Y 12 -W 530 -H 20 | Out-Null
                New-Label -Parent $contentPanel -Text "Tailscale/Caddy apps are not uninstalled globally. The destructive full-folder option is unchecked by default." -X 12 -Y 36 -W 530 -H 36 | Out-Null

                $script:uninstallChecklist = New-Object System.Windows.Forms.CheckedListBox
                $uninstallChecklist.Location = New-Object System.Drawing.Point(12, 70)
                $uninstallChecklist.Size = New-Object System.Drawing.Size(530, 230)
                $uninstallChecklist.CheckOnClick = $true
                $uninstallChecklist.DisplayMember = "Label"
                $contentPanel.Controls.Add($uninstallChecklist) | Out-Null

                $items = @(Get-UninstallItems)
                foreach ($item in $items) {
                    $index = $uninstallChecklist.Items.Add($item)
                    $uninstallChecklist.SetItemChecked($index, [bool]$item.Default)
                }

                New-Label -Parent $contentPanel -Text "Next screen shows a plain-language review of the selected uninstall actions." -X 12 -Y 314 -W 530 -H 20 | Out-Null
                return
            }

            $stepLabel.Text = "Step 3 of 6 - How do you want to access ComfyUI?"
            $btnBack.Enabled = $true
            $btnNext.Text = "Next >"

            New-Label -Parent $contentPanel -Text "ComfyUI will run on port 8188 with --listen 0.0.0.0, matching ComfyUI host settings." -X 12 -Y 12 -W 530 -H 20 | Out-Null
            New-Label -Parent $contentPanel -Text "Choose whether to add secure HTTPS access for Autorun on top:" -X 12 -Y 36 -W 530 -H 20 | Out-Null

            $script:radioCaddy = New-Object System.Windows.Forms.RadioButton
            $radioCaddy.Text = "Local HTTPS with Caddy"
            $radioCaddy.Location = New-Object System.Drawing.Point(24, 70)
            $radioCaddy.Size = New-Object System.Drawing.Size(500, 24)
            $contentPanel.Controls.Add($radioCaddy) | Out-Null

            New-Label -Parent $contentPanel -Text "Best for API clients or Autorun on this same Windows PC.`nCopy into Autorun: https://localhost:8443" -X 42 -Y 94 -W 500 -H 36 | Out-Null

            $script:radioTailscale = New-Object System.Windows.Forms.RadioButton
            $radioTailscale.Text = "Anywhere HTTPS with Tailscale"
            $radioTailscale.Location = New-Object System.Drawing.Point(24, 140)
            $radioTailscale.Size = New-Object System.Drawing.Size(500, 24)
            $contentPanel.Controls.Add($radioTailscale) | Out-Null

            New-Label -Parent $contentPanel -Text "Best for Autorun and private remote access. Requires a Tailscale account.`nYou can sign in or create an account during install." -X 42 -Y 164 -W 500 -H 42 | Out-Null

            $script:radioBoth = New-Object System.Windows.Forms.RadioButton
            $radioBoth.Text = "Both Caddy and Tailscale"
            $radioBoth.Location = New-Object System.Drawing.Point(24, 210)
            $radioBoth.Size = New-Object System.Drawing.Size(500, 24)
            $contentPanel.Controls.Add($radioBoth) | Out-Null

            New-Label -Parent $contentPanel -Text "Local HTTPS on this PC plus private remote HTTPS." -X 42 -Y 234 -W 500 -H 20 | Out-Null

            $script:radioNone = New-Object System.Windows.Forms.RadioButton
            $radioNone.Text = "No HTTPS proxy (API only - not compatible with Autorun)"
            $radioNone.Location = New-Object System.Drawing.Point(24, 270)
            $radioNone.Size = New-Object System.Drawing.Size(500, 24)
            $contentPanel.Controls.Add($radioNone) | Out-Null

            New-Label -Parent $contentPanel -Text "Only http://127.0.0.1:8188 on this computer.`nNot compatible with Autorun. Autorun requires a secure HTTPS connection." -X 42 -Y 294 -W 500 -H 42 | Out-Null

            switch ($script:selectedMode) {
                "Caddy" { $radioCaddy.Checked = $true }
                "Tailscale" { $radioTailscale.Checked = $true }
                "Both" { $radioBoth.Checked = $true }
                default { $radioNone.Checked = $true }
            }
        }
        3 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstall - Review selected actions"
                $btnBack.Enabled = $true
                $btnNext.Text = "Next >"
                $statusLabel.Text = "Review exactly what will be removed before continuing."

                $plan = Get-UninstallPlanText -Items $script:uninstallItems
                New-MultilineText -Parent $contentPanel -Text $plan -X 12 -Y 12 -W 530 -H 320 | Out-Null
                return
            }

            $script:selectedMode = Get-ModeFromRadio
            $stepLabel.Text = "Step 4 of 6 - Startup preference"
            $btnBack.Enabled = $true
            $btnNext.Text = "Next >"

            $startupHelp = switch ($script:selectedMode) {
                "Caddy" { "If enabled, Windows will start ComfyUI and Caddy automatically when you log in." }
                "Both" { "If enabled, Windows will start ComfyUI and Caddy automatically when you log in. Tailscale runs as a service." }
                "Tailscale" { "Tailscale normally runs as a Windows service. This only controls whether ComfyUI starts at login." }
                default { "If enabled, Windows will start the ComfyUI API server when you log in." }
            }

            $startupLabelText = switch ($script:selectedMode) {
                { $_ -in @("Caddy", "Both") } { "Start ComfyUI and Caddy when I log in to Windows" }
                default { "Start ComfyUI when I log in to Windows" }
            }

            New-Label -Parent $contentPanel -Text $startupHelp -X 12 -Y 12 -W 530 -H 40 | Out-Null

            $script:chkAutoStart = New-Object System.Windows.Forms.CheckBox
            $chkAutoStart.Text = $startupLabelText
            $chkAutoStart.Location = New-Object System.Drawing.Point(24, 70)
            $chkAutoStart.Size = New-Object System.Drawing.Size(500, 24)
            $chkAutoStart.Checked = $script:autoStart
            $contentPanel.Controls.Add($chkAutoStart) | Out-Null

            New-Label -Parent $contentPanel -Text "If you leave this unchecked, you can still start ComfyUI later from a desktop shortcut." -X 12 -Y 110 -W 530 -H 40 | Out-Null
        }
        4 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstall - EULA and Terms"
                $btnBack.Enabled = $true
                $btnNext.Text = "Uninstall"
                $statusLabel.Text = "Read the EULA and check the box to continue."

                $termsText = Get-InstallerTermsText
                New-MultilineText -Parent $contentPanel -Text $termsText -X 12 -Y 12 -W 530 -H 260 | Out-Null

                $script:chkAcceptTerms = New-Object System.Windows.Forms.CheckBox
                $chkAcceptTerms.Text = "I have read and agree to the End User License Agreement (EULA)"
                $chkAcceptTerms.Location = New-Object System.Drawing.Point(24, 282)
                $chkAcceptTerms.Size = New-Object System.Drawing.Size(500, 24)
                $chkAcceptTerms.Checked = $script:acceptedTerms
                $contentPanel.Controls.Add($chkAcceptTerms) | Out-Null

                New-Label -Parent $contentPanel -Text "After this, the uninstaller will remove only the items shown on the previous review screen." -X 12 -Y 312 -W 530 -H 30 | Out-Null
                return
            }

            $autoStartLocal = $script:autoStart -and ($script:selectedMode -in @("Caddy", "Both"))
            $autoStartComfy = $script:autoStart -and ($script:selectedMode -notin @("Caddy", "Both"))
            $script:choices = New-InstallChoices -Mode $script:selectedMode -AutoStartLocal $autoStartLocal -AutoStartComfy $autoStartComfy -UseExistingInstall $script:useExistingInstall -AcceptedTerms $false

            $stepLabel.Text = "Step 5 of 6 - Review before install"
            $btnBack.Enabled = $true
            $btnNext.Text = "Next >"
            $statusLabel.Text = "Review everything below, then continue to the EULA."

            $manifest = Get-InstallManifestText -Choices $script:choices -Sources $sources
            New-MultilineText -Parent $contentPanel -Text $manifest -X 12 -Y 12 -W 530 -H 350 | Out-Null
        }
        5 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstalling..."
                $btnBack.Visible = $false
                $btnNext.Visible = $false
                $btnCancel.Visible = $false
                $btnClose.Visible = $false
                $progressBar.Visible = $true
                $progressBar.Style = "Continuous"
                $progressBar.Value = 0
                $statusLabel.Text = "Please wait while selected items are removed."

                $script:GuiLogBox = New-MultilineText -Parent $contentPanel -Text "" -X 12 -Y 12 -W 530 -H 320 -ReadOnly $true
                $GuiLogBox.Font = New-Object System.Drawing.Font("Consolas", 9)
                return
            }

            $stepLabel.Text = "Step 6 of 6 - EULA and Terms"
            $btnBack.Enabled = $true
            $btnNext.Text = "Install"
            $statusLabel.Text = "Read the EULA and check the box to continue."

            $termsText = Get-InstallerTermsText
            New-MultilineText -Parent $contentPanel -Text $termsText -X 12 -Y 12 -W 530 -H 280 | Out-Null

            $script:chkAcceptTerms = New-Object System.Windows.Forms.CheckBox
            $chkAcceptTerms.Text = "I have read and agree to the End User License Agreement (EULA)"
            $chkAcceptTerms.Location = New-Object System.Drawing.Point(24, 302)
            $chkAcceptTerms.Size = New-Object System.Drawing.Size(500, 24)
            $chkAcceptTerms.Checked = $script:acceptedTerms
            $contentPanel.Controls.Add($chkAcceptTerms) | Out-Null
        }
        6 {
            if ($script:operation -eq "Uninstall") {
                $stepLabel.Text = "Uninstall complete"
                $btnBack.Visible = $false
                $btnNext.Visible = $false
                $btnCancel.Visible = $false
                $btnClose.Visible = $true
                $progressBar.Visible = $false
                $statusLabel.Text = "Selected uninstall actions finished."

                New-MultilineText -Parent $contentPanel -Text (Get-UninstallSummaryText) -X 12 -Y 12 -W 530 -H 320 | Out-Null
                return
            }

            $stepLabel.Text = "Installing..."
            $btnBack.Visible = $false
            $btnNext.Visible = $false
            $btnCancel.Visible = $false
            $btnClose.Visible = $false
            $progressBar.Visible = $true
            $progressBar.Style = "Continuous"
            $progressBar.Value = 0
            $statusLabel.Text = "Please wait. This may take several minutes."

            $script:GuiLogBox = New-MultilineText -Parent $contentPanel -Text "" -X 12 -Y 12 -W 530 -H 350 -ReadOnly $true
            $GuiLogBox.Font = New-Object System.Drawing.Font("Consolas", 9)
        }
        7 {
            $stepLabel.Text = "Done"
            $btnBack.Visible = $false
            $btnNext.Visible = $false
            $btnCancel.Visible = $false
            $btnClose.Visible = $true
            $progressBar.Visible = $false
            $statusLabel.Text = "Installation finished."

            $summary = Get-FinalSummaryText -Choices $script:choices
            New-MultilineText -Parent $contentPanel -Text $summary -X 12 -Y 12 -W 530 -H 350 | Out-Null
        }
    }
}

function Start-InstallJob {
    $script:wizardStep = 6
    Show-WizardPage

    if ($script:choices.UseTailscale) {
        [System.Windows.Forms.MessageBox]::Show(
            "Tailscale requires an account.`n`nDuring install, Tailscale may open a browser sign-in page. Sign into your existing account or create one if needed.`n`nAt the end, the installer will show this PC's Tailscale HTTPS URL. Copy and paste that URL into Autorun.",
            "Tailscale account required",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }

    if ($script:choices.UseCaddy -and -not (Test-IsAdmin)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Caddy certificate trust may need Administrator rights.`n`nIf HTTPS shows a browser warning, run the installer again as Administrator or trust the certificate manually.",
            "Administrator note",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }

    try {
        Write-Info "Installer started."
        Invoke-ComfyUIInstallPipeline -Choices $script:choices -Sources $sources
        $script:wizardStep = 7
        Show-WizardPage
    }
    catch {
        Write-Info "ERROR: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show(
            "Install failed:`n`n$($_.Exception.Message)`n`nLog file:`n$InstallLog",
            "Install failed",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        $form.Close()
    }
}

function Start-UninstallJob {
    $script:wizardStep = 5
    Show-WizardPage

    try {
        Write-Info "Uninstaller started."
        Invoke-ComfyUIUninstallPipeline -Items $script:uninstallItems
        $script:wizardStep = 6
        Show-WizardPage
    }
    catch {
        Write-Info "ERROR: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show(
            "Uninstall failed:`n`n$($_.Exception.Message)`n`nLog file:`n$InstallLog",
            "Uninstall failed",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        $form.Close()
    }
}

$btnBack.Add_Click({
    if ($script:wizardStep -gt 0) {
        $script:wizardStep--
        Show-WizardPage
    }
})

$btnNext.Add_Click({
    if ($script:wizardStep -eq 0) {
        if ($script:radioUninstall.Checked) {
            $script:operation = "Uninstall"
        }
        else {
            $script:operation = "Install"
        }
    }
    if ($script:wizardStep -eq 1) {
        if (-not (Test-AndSetInstallPath)) { return }
    }
    if ($script:operation -eq "Uninstall" -and $script:wizardStep -eq 2) {
        $script:uninstallItems = @(Get-SelectedUninstallItems)
        if ($script:uninstallItems.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show(
                "Select at least one uninstall action.",
                "Nothing selected",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }
    }
    if ($script:operation -eq "Uninstall" -and $script:wizardStep -eq 4) {
        $script:acceptedTerms = $chkAcceptTerms.Checked
        if (-not $script:acceptedTerms) {
            [System.Windows.Forms.MessageBox]::Show(
                "You must accept the EULA before uninstalling.",
                "EULA required",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }
        Write-Info "User accepted Terms and Conditions for uninstall."
        Start-UninstallJob
        return
    }
    if ($script:wizardStep -eq 5) {
        $script:acceptedTerms = $chkAcceptTerms.Checked
        if (-not $script:acceptedTerms) {
            [System.Windows.Forms.MessageBox]::Show(
                "You must accept the EULA before installing.",
                "EULA required",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }
        $script:choices = New-InstallChoices -Mode $script:choices.Mode -AutoStartLocal $script:choices.AutoStartLocal -AutoStartComfy $script:choices.AutoStartComfy -UseExistingInstall $script:choices.UseExistingInstall -AcceptedTerms $true
        Write-Info "User accepted Terms and Conditions."
        Start-InstallJob
        return
    }
    if ($script:operation -eq "Install" -and $script:wizardStep -eq 2) {
        $script:selectedMode = Get-ModeFromRadio
    }
    if ($script:operation -eq "Install" -and $script:wizardStep -eq 3) {
        $script:autoStart = $chkAutoStart.Checked
    }
    $script:wizardStep++
    Show-WizardPage
})

$btnCancel.Add_Click({
    if ([System.Windows.Forms.MessageBox]::Show(
            "Cancel setup? Nothing has been installed yet on this screen.",
            "Cancel install",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question
        ) -eq [System.Windows.Forms.DialogResult]::Yes) {
        $form.Close()
    }
})

$btnClose.Add_Click({ $form.Close() })

$form.Add_FormClosed({
    if ($picLogo.Image) {
        $picLogo.Image.Dispose()
    }
})

$form.Add_Shown({ Show-WizardPage })
[void]$form.ShowDialog()
