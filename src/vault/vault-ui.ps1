<#
.SYNOPSIS
  Hermes Angel — Native Windows GUI Dialogs for Passphrase Vault & Setup
.DESCRIPTION
  Provides sleek, dark-themed, DPI-aware native Windows Forms dialogs using built-in
  .NET (zero external dependencies):
    - Show-AngelUnlockDialog       (Unlock vault OR continue in Guest / Ephemeral mode)
    - Show-AngelFirstProtectDialog (One-time friendly prompt after first login)
    - Show-AngelSetPassphraseDialog (Create/confirm a passphrase with Show toggle)
    - Show-AngelVaultManagerDialog (Full graphical Vault Manager for Manage-Vault.bat)
    - Show-AngelErrorDialog        (Friendly error box when launched windowless)
#>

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
        AccentHov = [System.Drawing.Color]::FromArgb(105, 172, 252)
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
    $f.ClientSize = New-Object System.Drawing.Size($Width, $Height)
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
        if (Test-Path $icoPath) {
            $f.Icon = New-Object System.Drawing.Icon($icoPath)
        }
    } catch {}
    $f.Add_Shown({ $this.Activate() })
    return $f
}

function New-AngelButton([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [System.Drawing.Color]$Bg, [System.Drawing.Color]$Fg) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $Text
    $btn.Location = New-Object System.Drawing.Point($X, $Y)
    $btn.Size = New-Object System.Drawing.Size($W, $H)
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
    $tb.Location = New-Object System.Drawing.Point($X, $Y)
    $tb.Size = New-Object System.Drawing.Size($W, 28)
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
    $form = New-AngelForm -Title "Hermes Angel — Set Passphrase" -Width 440 -Height 285

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = $HeaderText
    $lblH.Location = New-Object System.Drawing.Point(24, 18)
    $lblH.Size = New-Object System.Drawing.Size(392, 28)
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13)
    $form.Controls.Add($lblH)

    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Text = $SubText
    $lblS.Location = New-Object System.Drawing.Point(24, 48)
    $lblS.Size = New-Object System.Drawing.Size(392, 36)
    $lblS.ForeColor = $c.Muted
    $form.Controls.Add($lblS)

    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = "Passphrase (at least 6 characters)"
    $l1.Location = New-Object System.Drawing.Point(24, 92)
    $l1.Size = New-Object System.Drawing.Size(392, 20)
    $l1.ForeColor = $c.Muted
    $form.Controls.Add($l1)

    $tb1 = New-AngelPasswordBox 24 114 392
    $form.Controls.Add($tb1)

    $l2 = New-Object System.Windows.Forms.Label
    $l2.Text = "Confirm passphrase"
    $l2.Location = New-Object System.Drawing.Point(24, 150)
    $l2.Size = New-Object System.Drawing.Size(392, 20)
    $l2.ForeColor = $c.Muted
    $form.Controls.Add($l2)

    $tb2 = New-AngelPasswordBox 24 172 392
    $form.Controls.Add($tb2)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = "Show passphrase"
    $chkShow.Location = New-Object System.Drawing.Point(24, 204)
    $chkShow.Size = New-Object System.Drawing.Size(150, 22)
    $chkShow.ForeColor = $c.Muted
    $chkShow.Add_CheckedChanged({
        $tb1.UseSystemPasswordChar = -not $chkShow.Checked
        $tb2.UseSystemPasswordChar = -not $chkShow.Checked
    })
    $form.Controls.Add($chkShow)

    $lblErr = New-Object System.Windows.Forms.Label
    $lblErr.Text = ""
    $lblErr.Location = New-Object System.Drawing.Point(180, 206)
    $lblErr.Size = New-Object System.Drawing.Size(236, 20)
    $lblErr.ForeColor = $c.Danger
    $lblErr.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $form.Controls.Add($lblErr)

    $resultSec = $null
    $btnOk = New-AngelButton "Lock Login" 276 234 140 34 $c.Accent ([System.Drawing.Color]::White)
    $btnCancel = New-AngelButton "Cancel" 166 234 100 34 $c.Secondary $c.Text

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

function Show-AngelFirstProtectDialog {
    <#
    .OUTPUTS
      "Lock" | "Dismiss" | "Skip"
    #>
    if (-not (Test-AngelGuiAvailable)) { return "Skip" }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel" -Width 460 -Height 235

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "Protect Your Saved Login?"
    $lblH.Location = New-Object System.Drawing.Point(24, 20)
    $lblH.Size = New-Object System.Drawing.Size(412, 30)
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13.5)
    $form.Controls.Add($lblH)

    $lblBody = New-Object System.Windows.Forms.Label
    $lblBody.Text = "Your Hermes Cloud login is saved on this USB so it works on any computer.`r`n`r`nLocking it with a passphrase protects your account if this USB drive is ever lost or stolen. You can change or remove it anytime in HermesAngel\Advanced\Manage-Vault.bat."
    $lblBody.Location = New-Object System.Drawing.Point(24, 56)
    $lblBody.Size = New-Object System.Drawing.Size(412, 102)
    $lblBody.ForeColor = $c.Muted
    $form.Controls.Add($lblBody)

    $script:angelFirstChoice = "Skip"
    $btnLock = New-AngelButton "Lock with Passphrase" 236 176 200 36 $c.Accent ([System.Drawing.Color]::White)
    $btnNo   = New-AngelButton "Keep Instant Launch" 24 176 200 36 $c.Secondary $c.Text

    $btnLock.Add_Click({
        $script:angelFirstChoice = "Lock"
        $form.Close()
    })
    $btnNo.Add_Click({
        $script:angelFirstChoice = "Dismiss"
        $form.Close()
    })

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
    <#
    .OUTPUTS
      Hashtable: @{ Action = "Unlocked"|"Guest"|"Cancel"; PassphraseSecure = <SecureString or $null> }
    #>
    if (-not (Test-AngelGuiAvailable)) { return $null }
    $c = New-AngelColors
    $form = New-AngelForm -Title "Hermes Angel — Unlock" -Width 440 -Height 245

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "Unlock Hermes Angel"
    $lblH.Location = New-Object System.Drawing.Point(24, 18)
    $lblH.Size = New-Object System.Drawing.Size(392, 28)
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 13.5)
    $form.Controls.Add($lblH)

    $subMsg = "Enter your passphrase to unlock your saved Hermes Cloud login. It will automatically re-lock when you close Hermes Light."
    if ($HasLeftoverPlaintext) {
        $subMsg = "Enter your passphrase to unlock your saved login (a leftover session file from an unexpected shutdown will be cleaned up automatically)."
    }
    $lblS = New-Object System.Windows.Forms.Label
    $lblS.Text = $subMsg
    $lblS.Location = New-Object System.Drawing.Point(24, 50)
    $lblS.Size = New-Object System.Drawing.Size(392, 42)
    $lblS.ForeColor = $c.Muted
    $form.Controls.Add($lblS)

    $tb = New-AngelPasswordBox 24 102 392
    $form.Controls.Add($tb)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = "Show"
    $chkShow.Location = New-Object System.Drawing.Point(24, 138)
    $chkShow.Size = New-Object System.Drawing.Size(80, 22)
    $chkShow.ForeColor = $c.Muted
    $chkShow.Add_CheckedChanged({ $tb.UseSystemPasswordChar = -not $chkShow.Checked })
    $form.Controls.Add($chkShow)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = ""
    $lblStatus.Location = New-Object System.Drawing.Point(110, 140)
    $lblStatus.Size = New-Object System.Drawing.Size(306, 22)
    $lblStatus.ForeColor = $c.Danger
    $lblStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $form.Controls.Add($lblStatus)

    $btnUnlock = New-AngelButton "Unlock" 296 184 120 36 $c.Accent ([System.Drawing.Color]::White)
    $btnGuest  = New-AngelButton "Continue Without Login (Guest)" 24 184 256 36 $c.Secondary $c.Text

    $script:angelUnlockResult = @{ Action = "Cancel"; PassphraseSecure = $null }
    $script:angelUnlockTries = 0

    $btnUnlock.Add_Click({
        if (-not $tb.Text) {
            $lblStatus.ForeColor = $c.Danger
            $lblStatus.Text = "Please enter your passphrase."
            $tb.Focus()
            return
        }
        $btnUnlock.Enabled = $false
        $btnGuest.Enabled = $false
        $tb.Enabled = $false
        $lblStatus.ForeColor = $c.Accent
        $lblStatus.Text = "Unlocking..."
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
            $btnUnlock.Enabled = $true
            $btnGuest.Enabled = $true
            $tb.Enabled = $true
            if ($_.Exception.Message -eq "INVALID_PASSPHRASE") {
                if ($script:angelUnlockTries -ge 5) {
                    $lblStatus.ForeColor = $c.Danger
                    $lblStatus.Text = "Too many wrong attempts."
                    $btnUnlock.Enabled = $false
                } else {
                    $lblStatus.ForeColor = $c.Danger
                    $lblStatus.Text = "Wrong passphrase — try again."
                    $tb.Focus()
                }
            } else {
                $lblStatus.ForeColor = $c.Danger
                $lblStatus.Text = "Could not open vault."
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
    $form = New-AngelForm -Title "Hermes Angel — Login Protection" -Width 460 -Height 360

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.Text = "USB Login Protection"
    $lblH.Location = New-Object System.Drawing.Point(24, 18)
    $lblH.Size = New-Object System.Drawing.Size(412, 28)
    $lblH.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 14)
    $form.Controls.Add($lblH)

    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(24, 56)
    $card.Size = New-Object System.Drawing.Size(412, 66)
    $card.BackColor = $c.Card
    $form.Controls.Add($card)

    $lblBadge = New-Object System.Windows.Forms.Label
    $lblBadge.Location = New-Object System.Drawing.Point(14, 10)
    $lblBadge.Size = New-Object System.Drawing.Size(384, 22)
    $lblBadge.Font = New-Object System.Drawing.Font("Segoe UI Semibold", 10.5)
    $card.Controls.Add($lblBadge)

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Location = New-Object System.Drawing.Point(14, 34)
    $lblDesc.Size = New-Object System.Drawing.Size(384, 24)
    $lblDesc.ForeColor = $c.Muted
    $card.Controls.Add($lblDesc)

    $btnLock   = New-AngelButton "Lock Saved Login with Passphrase" 24 138 412 36 $c.Accent ([System.Drawing.Color]::White)
    $btnChange = New-AngelButton "Change Passphrase"                24 182 412 36 $c.Secondary $c.Text
    $btnRemove = New-AngelButton "Switch to Instant Launch (Remove Passphrase)" 24 226 412 36 $c.Secondary $c.Text
    $btnWipe   = New-AngelButton "Sign Out & Wipe Saved Login from USB"         24 270 412 36 $c.Danger ([System.Drawing.Color]::White)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Location = New-Object System.Drawing.Point(24, 318)
    $lblMsg.Size = New-Object System.Drawing.Size(320, 26)
    $lblMsg.ForeColor = $c.Green
    $form.Controls.Add($lblMsg)

    $btnClose = New-AngelButton "Close" 352 314 84 30 $c.Secondary $c.Text
    $btnClose.Add_Click({ $form.Close() })
    $form.Controls.Add($btnClose)

    $refreshState = {
        $st = (& $VaultScript -Action status -HermesHome $HermesHome | Out-String).Trim()
        switch ($st) {
            "LOCKED" {
                $lblBadge.Text = "Protected (Passphrase Locked)"
                $lblBadge.ForeColor = $c.Green
                $lblDesc.Text = "Your saved login is encrypted on this USB until unlocked."
                $btnLock.Enabled = $false
                $btnChange.Enabled = $true
                $btnRemove.Enabled = $true
                $btnWipe.Enabled = $true
            }
            "PLAINTEXT" {
                $lblBadge.Text = "Instant Launch (Not Passphrase-Locked)"
                $lblBadge.ForeColor = $c.Amber
                $lblDesc.Text = "Anyone with physical access to this USB can use your login."
                $btnLock.Enabled = $true
                $btnChange.Enabled = $false
                $btnRemove.Enabled = $false
                $btnWipe.Enabled = $true
            }
            "MIXED" {
                $lblBadge.Text = "Needs Cleanup (Session Left Open)"
                $lblBadge.ForeColor = $c.Danger
                $lblDesc.Text = "Click Lock below to re-encrypt and clean up the open session."
                $btnLock.Enabled = $true
                $btnChange.Enabled = $false
                $btnRemove.Enabled = $true
                $btnWipe.Enabled = $true
            }
            default {
                $lblBadge.Text = "No Saved Login Yet"
                $lblBadge.ForeColor = $c.Muted
                $lblDesc.Text = "Launch Hermes Angel and sign in first, then return here."
                $btnLock.Enabled = $false
                $btnChange.Enabled = $false
                $btnRemove.Enabled = $false
                $btnWipe.Enabled = $false
            }
        }
    }

    $btnLock.Add_Click({
        $sec = Show-AngelSetPassphraseDialog
        if (-not $sec) { return }
        $lblMsg.ForeColor = $c.Accent; $lblMsg.Text = "Encrypting saved login..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $sec
            Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $HermesHome ".vault-prompt-dismissed")
            $lblMsg.ForeColor = $c.Green; $lblMsg.Text = "Done! Your USB login is now locked."
        } catch {
            $lblMsg.ForeColor = $c.Danger; $lblMsg.Text = "Lock failed."
            Show-AngelErrorDialog "Lock Failed" $_.Exception.Message
        }
        & $refreshState
    })

    $btnChange.Add_Click({
        $cur = Show-AngelUnlockDialog -VaultScript $VaultScript -HermesHome $HermesHome
        if (-not $cur -or $cur.Action -ne "Unlocked") { return }
        $newSec = Show-AngelSetPassphraseDialog -HeaderText "Choose a New Passphrase" -SubText "Enter your new passphrase twice."
        if (-not $newSec) {
            # Re-lock with current passphrase since UnlockDialog wrote plaintext
            & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $cur.PassphraseSecure
            return
        }
        $lblMsg.ForeColor = $c.Accent; $lblMsg.Text = "Updating passphrase..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $newSec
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
        $cur = Show-AngelUnlockDialog -VaultScript $VaultScript -HermesHome $HermesHome
        if (-not $cur -or $cur.Action -ne "Unlocked") { return }
        try {
            & $VaultScript -Action unlock -HermesHome $HermesHome -PassphraseSecure $cur.PassphraseSecure
            $lblMsg.ForeColor = $c.Amber; $lblMsg.Text = "Passphrase removed (instant launch active)."
        } catch {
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
            & $VaultScript -Action wipe -HermesHome $HermesHome -Force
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
