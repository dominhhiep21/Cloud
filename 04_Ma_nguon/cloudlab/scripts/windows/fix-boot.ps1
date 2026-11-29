$ErrorActionPreference = 'Stop'
$log = 'D:\CloudLab\fix-boot.log'
Start-Transcript -Path $log -Force | Out-Null
try {
    $vmName = 'CloudLab'
    $iso = 'D:\CloudLab\downloads\ubuntu-24.04.5-live-server-amd64.iso'

    if (-not (Test-Path $iso)) { throw "ISO not found: $iso" }

    $vm = Get-VM -Name $vmName
    if ($vm.State -ne 'Off') {
        Write-Host "Stopping VM $vmName (state: $($vm.State))..."
        Stop-VM -Name $vmName -Force
        Start-Sleep -Seconds 2
    }

    Write-Host 'Disabling Secure Boot...'
    Set-VMFirmware -VMName $vmName -EnableSecureBoot Off

    Write-Host 'Re-attaching Ubuntu ISO...'
    $dvd = Get-VMDvdDrive -VMName $vmName -ErrorAction SilentlyContinue
    if ($null -eq $dvd) {
        Add-VMDvdDrive -VMName $vmName -Path $iso
    } else {
        Set-VMDvdDrive -VMName $vmName -Path $iso
    }

    $dvd = Get-VMDvdDrive -VMName $vmName
    Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd

    Write-Host 'Starting VM...'
    Start-VM -Name $vmName
    Start-Sleep -Seconds 3

    Get-VM -Name $vmName | Format-List Name,State,MemoryStartup,ProcessorCount
    Get-VMDvdDrive -VMName $vmName | Format-List Path,ControllerNumber,ControllerLocation
    Get-VMFirmware -VMName $vmName | Format-List EnableSecureBoot,FirstBootDevice

    Start-Process vmconnect.exe -ArgumentList 'localhost', $vmName
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 1
}
finally {
    Stop-Transcript | Out-Null
}
