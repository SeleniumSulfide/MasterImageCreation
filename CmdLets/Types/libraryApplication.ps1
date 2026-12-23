#Requires -Version 5.1

class DeploymentPhase {
    [string[]] $PreScriptBlocks  = @()
    [string[]] $Applications     = @()
    [object[]] $RegistrySettings = @()
    [string[]] $PostScriptBlocks = @()

    DeploymentPhase() {}

    DeploymentPhase([psobject]$PhaseData) {
        if ($null -eq $PhaseData) { return }
        if ($PhaseData.PreScriptBlocks)  { $this.PreScriptBlocks  = @($PhaseData.PreScriptBlocks) }
        if ($PhaseData.Applications)     { $this.Applications     = @($PhaseData.Applications) }
        if ($PhaseData.RegistrySettings) { $this.RegistrySettings = @($PhaseData.RegistrySettings) }
        if ($PhaseData.PostScriptBlocks) { $this.PostScriptBlocks = @($PhaseData.PostScriptBlocks) }
    }

    [void] MergeFrom([psobject]$OverlayPhase) {
        if ($null -eq $OverlayPhase) { return }
        if ($OverlayPhase.PreScriptBlocks)  { $this.PreScriptBlocks  += @($OverlayPhase.PreScriptBlocks) }
        if ($OverlayPhase.Applications)     { $this.Applications     += @($OverlayPhase.Applications) }
        if ($OverlayPhase.RegistrySettings) { $this.RegistrySettings += @($OverlayPhase.RegistrySettings) }
        if ($OverlayPhase.PostScriptBlocks) { $this.PostScriptBlocks += @($OverlayPhase.PostScriptBlocks) }
    }
}

class DeploymentConfig {
    [string[]]  $Fileshares = @()
    [hashtable] $Variables  = @{}
    # Ordered dictionary preserves "0".."4" key ordering cleanly
    [System.Collections.Specialized.OrderedDictionary] $Phases = [ordered]@{}

    DeploymentConfig() {
        $this.InitializePhases(@('0', '1', '2', '3', '4'))
    }

    DeploymentConfig([string]$JsonPath) {
        if (-not (Test-Path -LiteralPath $JsonPath -PathType Leaf)) {
            throw [System.IO.FileNotFoundException]::new("Config file not found: $JsonPath")
        }
        $raw = Get-Content -LiteralPath $JsonPath -Raw -ErrorAction Stop
        $this.LoadFromJson($raw)
    }

    hidden [void] InitializePhases([string[]]$PhaseKeys) {
        $this.Phases.Clear()
        foreach ($key in $PhaseKeys) {
            $this.Phases[$key] = [DeploymentPhase]::new()
        }
    }

    [void] LoadFromJson([string]$JsonText) {
        $data = $JsonText | ConvertFrom-Json -ErrorAction Stop

        $this.Fileshares = if ($data.Fileshares) { @($data.Fileshares) } else { @() }

        $this.Variables = @{}
        if ($null -ne $data.Variables) {
            foreach ($prop in $data.Variables.PSObject.Properties) {
                $this.Variables[$prop.Name] = $prop.Value
            }
        }

        $this.InitializePhases(@('0', '1', '2', '3', '4'))
        if ($null -ne $data.Phases) {
            foreach ($prop in $data.Phases.PSObject.Properties) {
                $this.Phases[$prop.Name] = [DeploymentPhase]::new($prop.Value)
            }
        }
    }

    [void] ApplyOverlay([DeploymentConfig]$Overlay) {
        if ($null -eq $Overlay) { return }

        if ($Overlay.Fileshares.Count -gt 0) {
            $this.Fileshares = @($this.Fileshares + $Overlay.Fileshares | Select-Object -Unique)
        }

        foreach ($key in $Overlay.Variables.Keys) {
            $this.Variables[$key] = $Overlay.Variables[$key]
        }

        foreach ($phaseKey in $Overlay.Phases.Keys) {
            if (-not $this.Phases.Contains($phaseKey)) {
                $this.Phases[$phaseKey] = [DeploymentPhase]::new()
            }
            $this.Phases[$phaseKey].MergeFrom($Overlay.Phases[$phaseKey])
        }
    }

    [DeploymentPhase] GetPhase([string]$PhaseId) {
        if (-not $this.Phases.Contains($PhaseId)) {
            throw [System.Collections.Generic.KeyNotFoundException]::new("Phase '$PhaseId' does not exist.")
        }
        return $this.Phases[$PhaseId]
    }

    [string] ToJson([int]$Depth = 10) {
        $exportPhases = [ordered]@{}
        foreach ($key in $this.Phases.Keys) {
            $p = $this.Phases[$key]
            $exportPhases[$key] = [ordered]@{
                PreScriptBlocks  = @($p.PreScriptBlocks)
                Applications     = @($p.Applications)
                RegistrySettings = @($p.RegistrySettings)
                PostScriptBlocks = @($p.PostScriptBlocks)
            }
        }

        $payload = [ordered]@{
            Fileshares = @($this.Fileshares)
            Variables  = $this.Variables
            Phases     = $exportPhases
        }

        return ($payload | ConvertTo-Json -Depth $Depth)
    }
}