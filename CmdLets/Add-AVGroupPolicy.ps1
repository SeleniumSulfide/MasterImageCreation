#Requires -Version 5.1
#Requires -Modules GroupPolicy

<#
.SYNOPSIS
    Adds Microsoft Defender Antivirus exclusions to an existing GPO.

.DESCRIPTION
    Configures Defender Antivirus exclusion policies using
    Set-GPRegistryValue.

    Exclusions:
      - Omnissa Horizon
      - Omnissa App Volumes
      - Omnissa Dynamic Environment Manager
      - Microsoft FSLogix
      - FSLogix profile shares

    Existing GPO exclusion entries are preserved.

.NOTES
    Requires:
      - GroupPolicy PowerShell module
      - Permission to edit the target GPO
      - Domain connectivity

    Does not modify local Defender preferences.
#>

$ErrorActionPreference = 'Stop'

# ============================================================
# CONFIGURATION
# ============================================================

$GpoName = 'YOUR EXISTING GPO NAME'

$BaseKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Exclusions'

$RegistryKeys = @{
    Process   = "$BaseKey\Processes"
    Path      = "$BaseKey\Paths"
    Extension = "$BaseKey\Extensions"
}

# ============================================================
# PROCESS EXCLUSIONS
# ============================================================

$ProcessExclusions = @(

    # Horizon Agent
    'C:\Program Files\Omnissa\Horizon\Agent\bin\ws_scripthost.exe'
    'C:\Program Files\Omnissa\Horizon\Agent\bin\wsnm.exe'
    'C:\Program Files\Omnissa\Horizon\Agent\bin\wsnm_jms.exe'

    # Blast
    'C:\Program Files\Omnissa\Horizon\Agent\Blast\VMBlastS.exe'
    'C:\Program Files\Omnissa\Horizon\Agent\Blast\VMBlastW.exe'

    # Horizon Diagnostics
    'C:\Program Files\Omnissa\Horizon\Agent\DCT\hzdct.exe'
    'C:\Program Files\Omnissa\Horizon\Agent\DCT\ws_diag.exe'

    # Instant Clone
    'C:\Program Files\Omnissa\Horizon\Instant Clone Agent\omnissa-ic-ga.exe'

    # Dynamic Environment Manager
    'C:\Program Files\Immidio\Flex Profiles\FlexEngine.exe'
    'C:\Program Files\Immidio\Flex Profiles\FlexService.exe'
    'C:\Program Files\Immidio\Flex Profiles\Flex+ Self-Support.exe'

    # App Volumes
    'C:\Program Files\Omnissa\AppVolumes\Agent\svservice.exe'
    'C:\SnapVolumesTemp\svservice.exe'
    'C:\SVROOT\svservice.exe'
    'C:\{00000000-0000-0000-0000-000000000000}\SVROOT\svservice.exe'

    # FSLogix
    'C:\Program Files\FSLogix\Apps\frxccd.exe'
    'C:\Program Files\FSLogix\Apps\frxccds.exe'
    'C:\Program Files\FSLogix\Apps\frxsvc.exe'
)

# ============================================================
# PATH EXCLUSIONS
# ============================================================

$PathExclusions = @(

    # Horizon DLLs
    'C:\Program Files\Omnissa\Horizon\Agent\bin\tsdrvdisvc.dll'

    # FSLogix Drivers
    'C:\Program Files\FSLogix\Apps\frxdrv.sys'
    'C:\Program Files\FSLogix\Apps\frxdrvvt.sys'
    'C:\Program Files\FSLogix\Apps\frxccd.sys'

    # Dallas Profile Share
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHD'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHD.lock'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHD.meta'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHD.metadata'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHDX'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHDX.lock'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHDX.meta'
    '\\tmwdtadal902.tmw.com\Profiles$\*\*.VHDX.metadata'

    # Ashburn Profile Share
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHD'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHD.lock'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHD.meta'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHD.metadata'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHDX'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHDX.lock'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHDX.meta'
    '\\tmwdtaash901.tmw.com\Profiles$\*\*.VHDX.metadata'

    # Complete Profile Shares
    '\\tmwdtaash901.tmw.com\Profiles$'
    '\\tmwdtaash902.tmw.com\Profiles$'
)

# Also exclude executable binaries themselves.
# Process exclusions alone do not exclude the executable file.

$PathExclusions = @(
    $PathExclusions
    $ProcessExclusions
) | Sort-Object -Unique

# ============================================================
# EXTENSION EXCLUSIONS
# ============================================================

$ExtensionExclusions = @(

    '.VHD'
    '.VHD.lock'
    '.VHD.meta'
    '.VHD.metadata'

    '.VHDX'
    '.VHDX.lock'
    '.VHDX.meta'
    '.VHDX.metadata'
)

# ============================================================
# VALIDATE GPO
# ============================================================

Import-Module GroupPolicy -ErrorAction Stop

$Gpo = Get-GPO -Name $GpoName -ErrorAction Stop

Write-Host ""
Write-Host "Target GPO: $($Gpo.DisplayName)" -ForegroundColor Cyan
Write-Host "GPO GUID:   $($Gpo.Id)" -ForegroundColor Cyan
Write-Host "Domain:     $($Gpo.DomainName)" -ForegroundColor Cyan

# ============================================================
# BACKUP GPO
# ============================================================

$BackupPath = Join-Path $env:TEMP 'DefenderGPOBackup'

New-Item -Path $BackupPath -ItemType Directory -Force | Out-Null

$Backup = Backup-GPO `
    -Guid $Gpo.Id `
    -Path $BackupPath `
    -Comment 'Backup before Defender exclusion updates' `
    -ErrorAction Stop

Write-Host "GPO backup completed: $BackupPath" -ForegroundColor Green

# ============================================================
# ADD EXCLUSIONS
# ============================================================

$Results = [System.Collections.Generic.List[object]]::new()

function Add-GpoDefenderExclusion {

    param(
        [Parameter(Mandatory)]
        [ValidateSet('Process','Path','Extension')]
        [string]$Type,

        [Parameter(Mandatory)]
        [string[]]$Values
    )

    $RegistryKey = $RegistryKeys[$Type]

    Write-Host "`nConfiguring $Type exclusions..." -ForegroundColor Cyan

    # Retrieve existing GPO registry values.
    try {
        $Existing = @(
            Get-GPRegistryValue `
                -Guid $Gpo.Id `
                -Key $RegistryKey `
                -ErrorAction Stop
        )
    }
    catch {
        # A missing policy key is normal for a new exclusion category.
        # Individual writes below will still report any failures.
        $Existing = @()
    }

    $ExistingNames = @(
        $Existing |
            Where-Object { $_.ValueName } |
            ForEach-Object { $_.ValueName }
    )

    foreach ($Value in ($Values | Sort-Object -Unique)) {

        $Status = 'Unknown'
        $ErrorMessage = $null

        try {

            if ($Value -in $ExistingNames) {

                $Status = 'AlreadyExists'

            }
            else {

                Set-GPRegistryValue `
                    -Guid $Gpo.Id `
                    -Key $RegistryKey `
                    -ValueName $Value `
                    -Type String `
                    -Value '0' `
                    -ErrorAction Stop

                $Status = 'Added'

                Write-Host "[ADDED] $Type : $Value" -ForegroundColor Green
                Start-Sleep -Milliseconds 500
            }
        }
        catch {

            $Status = 'Failed'
            $ErrorMessage = $_.Exception.Message

            Write-Warning "Failed [$Type]: $Value - $ErrorMessage"
        }

        $Results.Add(
            [PSCustomObject]@{
                Type   = $Type
                Value  = $Value
                Status = $Status
                Error  = $ErrorMessage
            }
        )
    }
}

Add-GpoDefenderExclusion -Type Process   -Values $ProcessExclusions
Add-GpoDefenderExclusion -Type Path      -Values $PathExclusions
Add-GpoDefenderExclusion -Type Extension -Values $ExtensionExclusions

# ============================================================
# VERIFY GPO CONFIGURATION
# ============================================================

Write-Host "`nVerifying GPO registry settings..." -ForegroundColor Cyan

$Verification = foreach ($Type in @('Process','Path','Extension')) {

    $RegistryKey = $RegistryKeys[$Type]

    try {

        $Entries = @(
            Get-GPRegistryValue `
                -Guid $Gpo.Id `
                -Key $RegistryKey `
                -ErrorAction Stop
        )

        foreach ($Entry in $Entries) {

            if ($Entry.ValueName) {

                [PSCustomObject]@{
                    Type      = $Type
                    Exclusion = $Entry.ValueName
                    Value     = $Entry.Value
                }
            }
        }
    }
    catch {
        Write-Warning "Unable to verify $Type exclusions: $_"
    }
}

# ============================================================
# SUMMARY
# ============================================================

Write-Host "`n============================================" -ForegroundColor Cyan
Write-Host " Defender Antivirus GPO Exclusion Summary"
Write-Host "============================================" -ForegroundColor Cyan

$Results |
    Group-Object Type, Status |
    Select-Object Name, Count |
    Format-Table -AutoSize

Write-Host "`nGPO verification totals:" -ForegroundColor Cyan

$Verification |
    Group-Object Type |
    Select-Object Name, Count |
    Format-Table -AutoSize

$Missing = @(
    foreach ($Result in $Results) {

        $Found = $Verification | Where-Object {
            $_.Type -eq $Result.Type -and
            $_.Exclusion -eq $Result.Value -and
            [string]$_.Value -eq '0'
        }

        if (-not $Found) {
            $Result
        }
    }
)

if ($Missing.Count -gt 0) {

    Write-Warning "$($Missing.Count) exclusions could not be verified."

    $Missing |
        Format-Table Type, Value, Status, Error -AutoSize

}
else {

    Write-Host "All requested exclusions verified in GPO." -ForegroundColor Green
}

Write-Host "`nGPO update complete." -ForegroundColor Cyan
Write-Host "GPO: $GpoName"
Write-Host "Backup: $BackupPath"