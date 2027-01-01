<#
.SYNOPSIS
  Hermes Angel - Native Windows GUI Dialogs for Passphrase Vault & Setup
.DESCRIPTION
  Provides sleek, dark-themed, DPI-scaled native Windows Forms dialogs using built-in
  .NET (zero external dependencies):
    - Show-AngelUnlockDialog            (Unlock vault OR continue in Guest / Ephemeral mode)
    - Show-AngelVerifyPassphraseDialog  (Verify current passphrase in RAM without writing plaintext)
    - Show-AngelFirstProtectDialog      (One-time friendly prompt after first login)
    - Show-AngelSetPassphraseDialog     (Create/confirm a passphrase with Show toggle)
    - Show-AngelVaultManagerDialog      (Full graphical Vault Manager for Manage-Vault.bat)
    - Show-AngelErrorDialog             (Friendly error box when launched windowless)
#>

$script:AngelDpiScale = 1.0

function S([int]$px) {
    return [int][Math]::Round($px * $script:AngelDpiScale)
}

function Test-AngelGuiAvailable {
    try {
        if (-not [Environment]::UserInteractive) { return $false }
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        try {
            if (-not ('AngelDpiHelper' -as [type])) {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class AngelDpiHelper {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();
}
"@ -ErrorAction SilentlyContinue
            }
            [AngelDpiHelper]::SetProcessDPIAware() | Out-Null
        } catch {}
        [System.Windows.Forms.Application]::EnableVisualStyles()
        try {
            $tmp = New-Object System.Windows.Forms.Form
            $g = $tmp.CreateGraphics()
            try { $script:AngelDpiScale = [Math]::Max(1.0, $g.DpiX / 96.0) } finally { $g.Dispose(); $tmp.Dispose() }
        } catch {
            $script:AngelDpiScale = 1.0
        }
        return $true
    } catch {
        return $false
    }
}

function New-AngelColors {
    return @{
        Bg        = [System.Drawing.Color]::FromArgb(18, 21, 28)
        Card      = [System.Drawing.Color]::FromArgb(28, 33, 44)
        InputBg   = [System.Drawing.Color]::FromArgb(14, 17, 23)
        Border    = [System.Drawing.Color]::FromArgb(52, 61, 78)
        Text      = [System.Drawing.Color]::FromArgb(240, 244, 250)
        Muted     = [System.Drawing.Color]::FromArgb(156, 166, 184)
        Accent    = [System.Drawing.Color]::FromArgb(79, 156, 249)
        Secondary = [System.Drawing.Color]::FromArgb(44, 51, 66)
        Green     = [System.Drawing.Color]::FromArgb(46, 204, 113)
        Amber     = [System.Drawing.Color]::FromArgb(243, 156, 18)
        Danger    = [System.Drawing.Color]::FromArgb(220, 68, 68)
    }
}

function New-AngelForm([string]$Title, [int]$Width, [int]$Height) {
    $c = New-AngelColors
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title
    $f.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $f.ClientSize = New-Object System.Drawing.Size((S $Width), (S $Height))
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $f.TopMost = $true
    $f.BackColor = $c.Bg
    $f.ForeColor = $c.Text
    $f.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    try {
        $icoPath = Join-Path $PSScriptRoot "hermes-angel.ico"
        if (Test-Path -LiteralPath $icoPath) {
            $f.Icon = New-Object System.Drawing.Icon($icoPath)
        }
    } catch {}
    $f.Add_Shown({ $this.Activate() })
    return $f
}

function New-AngelButton([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [System.Drawing.Color]$Bg, [System.Drawing.Color]$Fg) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $Text
    $btn.Location = New-Object System.Drawing.Point((S $X), (S $Y))
    $btn.Size = New-Object System.Drawing.Size((S $W), (S $H))
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.BackColor = $Bg
    $btn.ForeColor = $Fg
    $btn.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 9.5)
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $btn
}

function New-AngelPasswordBox([int]$X, [int]$Y, [int]$W) {
    $c = New-AngelColors
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Location = New-Object System.Drawing.Point((S $X), (S $Y))
    $tb.Size = New-Object System.Drawing.Size((S $W), (S 28))
    $tb.BackColor = $c.InputBg
    $tb.ForeColor = $c.Text
    $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tb.Font = New-Object System.Drawing.Font("Segoe UI", 10.5)
    $tb.UseSystemPasswordChar = $true
    return $tb
}

function Show-AngelErrorDialog([string]$Title, [string]$Message) {
    if (Test-AngelGuiAvailable) {
        [System.Windows.Forms.MessageBox]::Show(
            $Message, $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    } else {
        Write-Host "[$Title] $Message" -ForegroundColor Red
    }
}

function Show-AngelSetPassphraseDialog {
    param(
        [string]$HeaderText = "Set a Passphrase for This USB",
        [string]$SubText = "You'll enter this once whenever you launch Hermes Angel to unlock your saved login."
    )
    if (-not (Test-AngelGuiAvailable)) { return $null }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel - Set Passphrase" -Width 448 -Height 296

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = $HeaderText
    $lblH.Location = New-Object System.Drawing.Point((S 24), (S 18))
    $lblH.Size = New-Object System.Drawing.Size((S 400), (S 30))
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13)
    $form.Controls.Add($lblH)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Text = $SubText
    $lblS.Location = New-Object System.Drawing.Point((S 24), (S 50))
    $lblS.Size = New-Object System.Drawing.Size((S 400), (S 40))
    $lblS.ForeColor = $c.Muted
    $form.Controls.Add($lblS)

    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = "Passphrase (at least 6 characters)"
    $l1.Location = New-Object System.Drawing.Point((S 24), (S 96))
    $l1.Size = New-Object System.Drawing.Size((S 400), (S 22))
    $l1.ForeColor = $c.Muted
    $form.Controls.Add($l1)

    $tb1 = New-AngelPasswordBox 24 120 400
    $form.Controls.Add($tb1)

    $l2 = New-Object System.Windows.Forms.Label
    $l2.Text = "Confirm passphrase"
    $l2.Location = New-Object System.Drawing.Point((S 24), (S 156))
    $l2.Size = New-Object System.Drawing.Size((S 400), (S 22))
    $l2.ForeColor = $c.Muted
    $form.Controls.Add($l2)

    $tb2 = New-AngelPasswordBox 24 180 400
    $form.Controls.Add($tb2)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = "Show passphrase"
    $chkShow.Location = New-Object System.Drawing.Point((S 24), (S 214))
    $chkShow.Size = New-Object System.Drawing.Size((S 160), (S 24))
    $chkShow.ForeColor = $c.Muted
    $chkShow.Add_CheckedChanged({
        $tb1.UseSystemPasswordChar = -not $chkShow.Checked
        $tb2.UseSystemPasswordChar = -not $chkShow.Checked
    })
    $form.Controls.Add($chkShow)

    $lblErr = New-Object System.Windows.Forms.Label
    $lblErr.Text = ""
    $lblErr.Location = New-Object System.Drawing.Point((S 188), (S 215))
    $lblErr.Size = New-Object System.Drawing.Size((S 236), (S 22))
    $lblErr.ForeColor = $c.Danger
    $lblErr.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $form.Controls.Add($lblErr)

    $btnOk = New-AngelButton "Lock Login" 284 246 140 36 $c.Accent ([System.Drawing.Color]::White)
    $btnCancel = New-AngelButton "Cancel" 172 246 102 36 $c.Secondary $c.Text

    $btnOk.Add_Click({
        if ($tb1.Text.Length -lt 6) {
            $lblErr.Text = "Use at least 6 characters."
            $tb1.Focus()
            return
        }
        if ($tb1.Text -cne $tb2.Text) {
            $lblErr.Text = "Passphrases don't match."
            $tb2.Clear()
            $tb2.Focus()
            return
        }
        $script:angelCapturedPass = ConvertTo-SecureString $tb1.Text -AsPlainText -Force
        $tb1.Clear(); $tb2.Clear()
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })
    $btnCancel.Add_Click({
        $tb1.Clear(); $tb2.Clear()
        $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Close()
    })

    $form.Controls.Add($btnOk)
    $form.Controls.Add($btnCancel)
    $form.AcceptButton = $btnOk
    $form.CancelButton = $btnCancel
    $form.Add_Shown({ $tb1.Focus() })

    $script:angelCapturedPass = $null
    $dr = $form.ShowDialog()
    $form.Dispose()
    if ($dr -eq [System.Windows.Forms.DialogResult]::OK) {
        $resultSec = $script:angelCapturedPass
        $script:angelCapturedPass = $null
        return $resultSec
    }
    return $null
}

function Show-AngelVerifyPassphraseDialog {
    param(
        [Parameter(Mandatory)][string]$VaultScript,
        [Parameter(Mandatory)][string]$HermesHome,
        [string]$HeaderText = "Enter Current Passphrase",
        [string]$SubText = "Verify your current passphrase before updating your vault."
    )
    if (-not (Test-AngelGuiAvailable)) { return $null }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel - Verify Passphrase" -Width 448 -Height 240

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = $HeaderText
    $lblH.Location = New-Object System.Drawing.Point((S 24), (S 18))
    $lblH.Size = New-Object System.Drawing.Size((S 400), (S 30))
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13)
    $form.Controls.Add($lblH)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Text = $SubText
    $lblS.Location = New-Object System.Drawing.Point((S 24), (S 52))
    $lblS.Size = New-Object System.Drawing.Size((S 400), (S 38))
    $lblS.ForeColor = $c.Muted
    $form.Controls.Add($lblS)

    $tb = New-AngelPasswordBox 24 98 400
    $form.Controls.Add($tb)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = "Show"
    $chkShow.Location = New-Object System.Drawing.Point((S 24), (S 136))
    $chkShow.Size = New-Object System.Drawing.Size((S 84), (S 24))
    $chkShow.ForeColor = $c.Muted
    $chkShow.Add_CheckedChanged({ $tb.UseSystemPasswordChar = -not $chkShow.Checked })
    $form.Controls.Add($chkShow)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = ""
    $lblStatus.Location = New-Object System.Drawing.Point((S 114), (S 138))
    $lblStatus.Size = New-Object System.Drawing.Size((S 310), (S 22))
    $lblStatus.ForeColor = $c.Danger
    $lblStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $form.Controls.Add($lblStatus)

    $btnOk = New-AngelButton "Continue" 294 182 130 36 $c.Accent ([System.Drawing.Color]::White)
    $btnCancel = New-AngelButton "Cancel" 182 182 102 36 $c.Secondary $c.Text

    $script:angelVerifiedPass = $null
    $script:angelVerifyTries = 0

    $btnOk.Add_Click({
        if (-not $tb.Text) {
            $lblStatus.ForeColor = $c.Danger
            $lblStatus.Text = "Please enter your passphrase."
            $tb.Focus()
            return
        }
        $btnOk.Enabled = $false; $btnCancel.Enabled = $false; $tb.Enabled = $false
        $lblStatus.ForeColor = $c.Accent; $lblStatus.Text = "Verifying..."
        [System.Windows.Forms.Application]::DoEvents()
        $sec = ConvertTo-SecureString $tb.Text -AsPlainText -Force
        try {
            & $VaultScript -Action verify -HermesHome $HermesHome -PassphraseSecure $sec
            $tb.Clear()
            $script:angelVerifiedPass = $sec
            $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $form.Close()
        } catch {
            $script:angelVerifyTries++
            $tb.Clear()
            $btnOk.Enabled = $true; $btnCancel.Enabled = $true; $tb.Enabled = $true
            if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                if ($script:angelVerifyTries -ge 5) {
                    $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Too many wrong attempts."
                    $btnOk.Enabled = $false
                } else {
                    $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Wrong passphrase - try again."
                    $tb.Focus()
                }
            } else {
                $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Vault verification failed."
                Show-AngelErrorDialog "Hermes Angel Vault Error" $_.Exception.Message
            }
        }
    })
    $btnCancel.Add_Click({
        $tb.Clear()
        $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Close()
    })

    $form.Controls.Add($btnOk)
    $form.Controls.Add($btnCancel)
    $form.AcceptButton = $btnOk
    $form.CancelButton = $btnCancel
    $form.Add_Shown({ $tb.Focus() })

    $dr = $form.ShowDialog()
    $form.Dispose()
    if ($dr -eq [System.Windows.Forms.DialogResult]::OK) {
        $ret = $script:angelVerifiedPass
        $script:angelVerifiedPass = $null
        return $ret
    }
    return $null
}

function Show-AngelFirstProtectDialog {
    if (-not (Test-AngelGuiAvailable)) { return "Skip" }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel" -Width 468 -Height 248

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "Protect Your Saved Login?"
    $lblH.Location = New-Object System.Drawing.Point((S 24), (S 20))
    $lblH.Size = New-Object System.Drawing.Size((S 420), (S 32))
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13.5)
    $form.Controls.Add($lblH)

    $lblBody = New-Object System.Windows.Forms.Label
    $lblBody.Text = "Your Hermes Cloud login is saved on this USB so it works on any computer.`r`n`r`nLocking it with a passphrase protects your account if this USB drive is ever lost or stolen. You can change or remove it anytime in HermesAngel\Advanced\Manage-Vault.bat."
    $lblBody.Location = New-Object System.Drawing.Point((S 24), (S 58))
    $lblBody.Size = New-Object System.Drawing.Size((S 420), (S 110))
    $lblBody.ForeColor = $c.Muted
    $form.Controls.Add($lblBody)

    $script:angelFirstChoice = "Skip"
    $btnLock = New-AngelButton "Lock with Passphrase" 244 186 200 38 $c.Accent ([System.Drawing.Color]::White)
    $btnNo   = New-AngelButton "Keep Instant Launch" 24 186 204 38 $c.Secondary $c.Text

    $btnLock.Add_Click({ $script:angelFirstChoice = "Lock"; $form.Close() })
    $btnNo.Add_Click({ $script:angelFirstChoice = "Dismiss"; $form.Close() })

    $form.Controls.Add($btnLock)
    $form.Controls.Add($btnNo)
    $form.AcceptButton = $btnLock
    $form.CancelButton = $btnNo

    $form.ShowDialog() | Out-Null
    $form.Dispose()
    return $script:angelFirstChoice
}

function Show-AngelUnlockDialog {
    param(
        [Parameter(Mandatory)][string]$VaultScript,
        [Parameter(Mandatory)][string]$HermesHome,
        [bool]$HasLeftoverPlaintext = $false
    )
    if (-not (Test-AngelGuiAvailable)) { return $null }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel - Unlock" -Width 448 -Height 254

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "Unlock Hermes Angel"
    $lblH.Location = New-Object System.Drawing.Point((S 24), (S 18))
    $lblH.Size = New-Object System.Drawing.Size((S 400), (S 30))
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13.5)
    $form.Controls.Add($lblH)

    $subMsg = "Enter your passphrase to unlock your saved Hermes Cloud login. It will automatically re-lock when you close Hermes Light."
    if ($HasLeftoverPlaintext) {
        $subMsg = "Enter your passphrase to unlock your saved login (a leftover session file from an unexpected shutdown will be cleaned up automatically)."
    }
    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Text = $subMsg
    $lblS.Location = New-Object System.Drawing.Point((S 24), (S 52))
    $lblS.Size = New-Object System.Drawing.Size((S 400), (S 46))
    $lblS.ForeColor = $c.Muted
    $form.Controls.Add($lblS)

    $tb = New-AngelPasswordBox 24 106 400
    $form.Controls.Add($tb)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = "Show"
    $chkShow.Location = New-Object System.Drawing.Point((S 24), (S 144))
    $chkShow.Size = New-Object System.Drawing.Size((S 84), (S 24))
    $chkShow.ForeColor = $c.Muted
    $chkShow.Add_CheckedChanged({ $tb.UseSystemPasswordChar = -not $chkShow.Checked })
    $form.Controls.Add($chkShow)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = ""
    $lblStatus.Location = New-Object System.Drawing.Point((S 114), (S 146))
    $lblStatus.Size = New-Object System.Drawing.Size((S 310), (S 22))
    $lblStatus.ForeColor = $c.Danger
    $lblStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $form.Controls.Add($lblStatus)

    $btnUnlock = New-AngelButton "Unlock" 304 192 120 38 $c.Accent ([System.Drawing.Color]::White)
    $btnGuest  = New-AngelButton "Continue Without Login (Guest)" 24 192 264 38 $c.Secondary $c.Text

    $script:angelUnlockResult = @{ Action = "Cancel"; PassphraseSecure = $null }
    $script:angelUnlockTries = 0

    $btnUnlock.Add_Click({
        if (-not $tb.Text) {
            $lblStatus.ForeColor = $c.Danger
            $lblStatus.Text = "Please enter your passphrase."
            $tb.Focus()
            return
        }
        $btnUnlock.Enabled = $false; $btnGuest.Enabled = $false; $tb.Enabled = $false
        $lblStatus.ForeColor = $c.Accent; $lblStatus.Text = "Unlocking..."
        [System.Windows.Forms.Application]::DoEvents()

        $sec = ConvertTo-SecureString $tb.Text -AsPlainText -Force
        try {
            & $VaultScript -Action decrypt -HermesHome $HermesHome -PassphraseSecure $sec
            $tb.Clear()
            $script:angelUnlockResult = @{ Action = "Unlocked"; PassphraseSecure = $sec }
            $form.Close()
        } catch {
            $script:angelUnlockTries++
            $tb.Clear()
            $btnUnlock.Enabled = $true; $btnGuest.Enabled = $true; $tb.Enabled = $true
            if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                if ($script:angelUnlockTries -ge 5) {
                    $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Too many wrong attempts."
                    $btnUnlock.Enabled = $false
                } else {
                    $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Wrong passphrase - try again."
                    $tb.Focus()
                }
            } else {
                $lblStatus.ForeColor = $c.Danger; $lblStatus.Text = "Could not open vault."
                Show-AngelErrorDialog "Hermes Angel Vault Error" $_.Exception.Message
            }
        }
    })

    $btnGuest.Add_Click({
        $tb.Clear()
        $script:angelUnlockResult = @{ Action = "Guest"; PassphraseSecure = $null }
        $form.Close()
    })

    $form.Controls.Add($btnUnlock)
    $form.Controls.Add($btnGuest)
    $form.AcceptButton = $btnUnlock
    $form.Add_Shown({ $tb.Focus() })

    $form.ShowDialog() | Out-Null
    $form.Dispose()
    return $script:angelUnlockResult
}

function Show-AngelVaultManagerDialog {
    param(
        [Parameter(Mandatory)][string]$VaultScript,
        [Parameter(Mandatory)][string]$HermesHome
    )
    if (-not (Test-AngelGuiAvailable)) { return $false }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel - Login Protection" -Width 472 -Height 374

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "USB Login Protection"
    $lblH.Location = New-Object System.Drawing.Point((S 24), (S 18))
    $lblH.Size = New-Object System.Drawing.Size((S 424), (S 30))
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 14)
    $form.Controls.Add($lblH)

    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point((S 24), (S 58))
    $card.Size = New-Object System.Drawing.Size((S 424), (S 70))
    $card.BackColor = $c.Card
    $form.Controls.Add($card)

    $lblBadge = New-Object System.Windows.Forms.Label
    $lblBadge.Location = New-Object System.Drawing.Point((S 14), (S 10))
    $lblBadge.Size = New-Object System.Drawing.Size((S 396), (S 24))
    $lblBadge.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 10.5)
    $card.Controls.Add($lblBadge)

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Location = New-Object System.Drawing.Point((S 14), (S 36))
    $lblDesc.Size = New-Object System.Drawing.Size((S 396), (S 26))
    $lblDesc.ForeColor = $c.Muted
    $card.Controls.Add($lblDesc)

    $btnLock   = New-AngelButton "Lock Saved Login with Passphrase"               24 144 424 38 $c.Accent ([System.Drawing.Color]::White)
    $btnChange = New-AngelButton "Change Passphrase"                              24 190 424 38 $c.Secondary $c.Text
    $btnRemove = New-AngelButton "Switch to Instant Launch (Remove Passphrase)"   24 236 424 38 $c.Secondary $c.Text
    $btnWipe   = New-AngelButton "Sign Out & Wipe Saved Login from USB"           24 282 424 38 $c.Danger ([System.Drawing.Color]::White)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Location = New-Object System.Drawing.Point((S 24), (S 332))
    $lblMsg.Size = New-Object System.Drawing.Size((S 330), (S 26))
    $lblMsg.ForeColor = $c.Green
    $form.Controls.Add($lblMsg)

    $btnClose = New-AngelButton "Close" 362 328 86 32 $c.Secondary $c.Text
    $btnClose.Add_Click({ $form.Close() })
    $form.Controls.Add($btnClose)

    $script:angelCurrentState = "EMPTY"
    $refreshState = {
        $st = (& $VaultScript -Action status -HermesHome $HermesHome | Out-String).Trim()
        $script:angelCurrentState = $st
        switch ($st) {
            "LOCKED" {
                $lblBadge.Text = "Protected (Passphrase Locked)"
                $lblBadge.ForeColor = $c.Green
                $lblDesc.Text = "Your saved login is encrypted on this USB until unlocked."
                $btnLock.Enabled = $false; $btnChange.Enabled = $true; $btnRemove.Enabled = $true; $btnWipe.Enabled = $true
            }
            "PLAINTEXT" {
                $lblBadge.Text = "Instant Launch (Not Passphrase-Locked)"
                $lblBadge.ForeColor = $c.Amber
                $lblDesc.Text = "Anyone with physical access to this USB can use your login."
                $btnLock.Enabled = $true; $btnChange.Enabled = $false; $btnRemove.Enabled = $false; $btnWipe.Enabled = $true
            }
            "MIXED" {
                $lblBadge.Text = "Needs Cleanup (Session Left Open)"
                $lblBadge.ForeColor = $c.Danger
                $lblDesc.Text = "Click Lock below to re-encrypt and clean up the open session."
                $btnLock.Enabled = $true; $btnChange.Enabled = $false; $btnRemove.Enabled = $true; $btnWipe.Enabled = $true
            }
            default {
                $lblBadge.Text = "No Saved Login Yet"
                $lblBadge.ForeColor = $c.Muted
                $lblDesc.Text = "Launch Hermes Angel and sign in first, then return here."
                $btnLock.Enabled = $false; $btnChange.Enabled = $false; $btnRemove.Enabled = $false; $btnWipe.Enabled = $false
            }
        }
    }

    $btnLock.Add_Click({
        $sec = Show-AngelSetPassphraseDialog
        if (-not $sec) { return }
        $lblMsg.ForeColor = $c.Accent; $lblMsg.Text = "Encrypting saved login..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $sec | Out-Null
            Remove-Item -LiteralPath (Join-Path $HermesHome ".vault-prompt-dismissed") -Force -ErrorAction SilentlyContinue
            $lblMsg.ForeColor = $c.Green; $lblMsg.Text = "Done! Your USB login is now locked."
        } catch {
            $lblMsg.ForeColor = $c.Danger; $lblMsg.Text = "Lock failed."
            Show-AngelErrorDialog "Lock Failed" $_.Exception.Message
        }
        & $refreshState
    })

    $btnChange.Add_Click({
        $oldSec = Show-AngelVerifyPassphraseDialog -VaultScript $VaultScript -HermesHome $HermesHome `
            -HeaderText "Enter Current Passphrase" -SubText "Verify your current passphrase before setting a new one."
        if (-not $oldSec) { return }
        $newSec = Show-AngelSetPassphraseDialog -HeaderText "Choose a New Passphrase" -SubText "Enter your new passphrase twice."
        if (-not $newSec) { return }
        $lblMsg.ForeColor = $c.Accent; $lblMsg.Text = "Updating passphrase..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            & $VaultScript -Action change-passphrase -HermesHome $HermesHome -OldPassphraseSecure $oldSec -PassphraseSecure $newSec | Out-Null
            $lblMsg.ForeColor = $c.Green; $lblMsg.Text = "Passphrase updated!"
        } catch {
            $lblMsg.ForeColor = $c.Danger; $lblMsg.Text = "Update failed."
            Show-AngelErrorDialog "Change Passphrase Failed" $_.Exception.Message
        }
        & $refreshState
    })

    $btnRemove.Add_Click({
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "Remove passphrase protection and switch back to instant launch?`r`n`r`nYou'll be asked for your current passphrase once.",
            "Remove Passphrase?",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $curSec = Show-AngelVerifyPassphraseDialog -VaultScript $VaultScript -HermesHome $HermesHome `
            -HeaderText "Remove Passphrase Protection" -SubText "Enter your current passphrase to switch back to instant launch."
        if (-not $curSec) { return }
        $lblMsg.ForeColor = $c.Accent; $lblMsg.Text = "Removing passphrase..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            if ($script:angelCurrentState -eq "MIXED") {
                # Preserve existing (potentially newer) plaintext token; securely delete .vault after verifying passphrase
                $vFile = Join-Path $HermesHome "gateway-connection-tokens.json.vault"
                if (Test-Path -LiteralPath $vFile) { Remove-Item -LiteralPath $vFile -Force }
            } else {
                & $VaultScript -Action unlock -HermesHome $HermesHome -PassphraseSecure $curSec | Out-Null
            }
            $lblMsg.ForeColor = $c.Amber; $lblMsg.Text = "Passphrase removed (instant launch active)."
        } catch {
            $lblMsg.ForeColor = $c.Danger; $lblMsg.Text = "Unlock failed."
            Show-AngelErrorDialog "Unlock Failed" $_.Exception.Message
        }
        & $refreshState
    })

    $btnWipe.Add_Click({
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "This permanently deletes your saved Hermes Cloud login from this USB drive.`r`n`r`nYou can sign back in anytime later. Continue?",
            "Wipe Saved Login?",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            & $VaultScript -Action wipe -HermesHome $HermesHome -Force | Out-Null
            $lblMsg.ForeColor = $c.Green; $lblMsg.Text = "Saved login securely wiped from USB."
        } catch {
            Show-AngelErrorDialog "Wipe Failed" $_.Exception.Message
        }
        & $refreshState
    })

    $form.Controls.Add($btnLock)
    $form.Controls.Add($btnChange)
    $form.Controls.Add($btnRemove)
    $form.Controls.Add($btnWipe)
    $form.CancelButton = $btnClose

    & $refreshState
    $form.ShowDialog() | Out-Null
    $form.Dispose()
    return $true
}
