function New-MasterTemplateVM {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Medium'
    )]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$VMName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Datacenter,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Cluster,

        [Parameter()]
        [string]$ResourcePool,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Datastore,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$PortGroup,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$VMFolder,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ISOPath,

        [Parameter()]
        [ValidateRange(1,128)]
        [int]$CPUCount = 4,

        [Parameter()]
        [ValidateRange(2,1024)]
        [int]$MemoryGB = 10,

        [Parameter()]
        [ValidateRange(32,2048)]
        [int]$DiskGB = 96,

        [Parameter()]
        [string]$GuestId = "windows11_64Guest",

        [Parameter()]
        [string]$LogPath = "C:\Logs\New-HorizonGoldenImageVM.log"
    )

    begin {

        function Write-Log {
            param(
                [string]$Message,
                [string]$Level = "INFO"
            )

            $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

            $Entry = "$Timestamp [$Level] $Message"

            Write-Verbose $Entry

            Add-Content -Path $LogPath -Value $Entry
        }

        if (-not (Test-Path (Split-Path $LogPath -Parent))) {
            New-Item -Path (Split-Path $LogPath -Parent) `
                     -ItemType Directory `
                     -Force | Out-Null
        }

        Write-Log "Starting VM build process."
    }

    process {

        try {

            Write-Log "Locating inventory objects."

            $DC = Get-Datacenter -Name $Datacenter -ErrorAction Stop
            $ClusterObj = Get-Cluster -Name $Cluster -Location $DC -ErrorAction Stop
            $DatastoreObj = Get-Datastore -Name $Datastore -ErrorAction Stop
            $FolderObj = Get-Folder -Name $VMFolder -ErrorAction Stop
            $NetworkObj = Get-VirtualPortGroup -Name $PortGroup -ErrorAction SilentlyContinue

            if (-not $NetworkObj) {
                $NetworkObj = Get-VDPortgroup -Name $PortGroup -ErrorAction Stop
            }

            if ($ResourcePool) {
                $ResourcePoolObj = Get-ResourcePool -Name $ResourcePool -ErrorAction Stop
            }
            else {
                $ResourcePoolObj = Get-Cluster $ClusterObj | Get-ResourcePool | Where-Object {
                    $_.Name -eq "Resources"
                }
            }

            if ($PSCmdlet.ShouldProcess($VMName,"Create Horizon Golden Image VM")) {

                Write-Log "Creating VM $VMName"

                $VM = New-VM `
                    -Name $VMName `
                    -Location $FolderObj `
                    -Datastore $DatastoreObj `
                    -ResourcePool $ResourcePoolObj `
                    -NumCpu $CPUCount `
                    -MemoryGB $MemoryGB `
                    -DiskGB $DiskGB `
                    -DiskStorageFormat Thin `
                    -GuestId $GuestId `
                    -NetworkName $PortGroup `
                    -ErrorAction Stop

                Write-Log "Configuring VM hardware."

                Set-VM `
                    -VM $VM `
                    -MemoryReservationGB $MemoryGB `
                    -Confirm:$false `
                    -ErrorAction Stop | Out-Null

                Get-HardDisk -VM $VM |
                    Set-HardDisk `
                    -StorageFormat Thin `
                    -Confirm:$false | Out-Null

                Get-ScsiController -VM $VM |
                    Set-ScsiController `
                    -Type ParaVirtual `
                    -Confirm:$false | Out-Null

                Get-NetworkAdapter -VM $VM |
                    Set-NetworkAdapter `
                    -Type Vmxnet3 `
                    -StartConnected:$true `
                    -Confirm:$false | Out-Null

                $Spec = New-Object VMware.Vim.VirtualMachineConfigSpec

                $Spec.Firmware = "efi"

                $BootOptions = New-Object VMware.Vim.VirtualMachineBootOptions
                $BootOptions.EfiSecureBootEnabled = $true

                $Spec.BootOptions = $BootOptions

                $Spec.MemoryReservationLockedToMax = $true

                $Spec.CpuHotAddEnabled = $false
                $Spec.MemoryHotAddEnabled = $false

                $Spec.ExtraConfig += New-Object VMware.Vim.OptionValue -Property @{
                    Key   = "devices.hotplug"
                    Value = "false"
                }

                $VMView = Get-View $VM.Id

                Write-Log "Applying EFI/SecureBoot/HotPlug settings."

                $TaskMoRef = $VMView.ReconfigVM_Task($Spec)

                Get-Task |
                    Where-Object {$_.Id -eq ("Task-$($TaskMoRef.Value)") } |
                    Wait-Task | Out-Null

                Write-Log "Adding virtual TPM."

                New-VTpm `
                    -VM $VM `
                    -ErrorAction Stop | Out-Null

                Write-Log "Mounting ISO $ISOPath"

                $CD = Get-CDDrive -VM $VM

                Set-CDDrive `
                    -CDDrive $CD `
                    -IsoPath $ISOPath `
                    -Connected:$true `
                    -StartConnected:$true `
                    -Confirm:$false | Out-Null

                Write-Log "Powering on VM."

                Start-VM `
                    -VM $VM `
                    -Confirm:$false `
                    -ErrorAction Stop | Out-Null

                Write-Log "VM build completed successfully."

                Get-VM -Name $VMName
            }
        }
        catch {

            Write-Log $_.Exception.Message "ERROR"

            throw
        }
    }

    end {

        Write-Log "Processing finished."
    }
}