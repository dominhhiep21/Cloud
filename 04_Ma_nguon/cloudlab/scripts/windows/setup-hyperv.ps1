$ErrorActionPreference = 'Stop'
$log = 'D:\CloudLab\setup-hyperv.log'
Start-Transcript -Path $log -Force | Out-Null
try {
    $vmName = 'CloudLab'
    $vm = Get-VM -Name $vmName

    if ($vm.State -ne 'Off') {
        Write-Host "Stopping VM $vmName (state: $($vm.State))..."
        Stop-VM -Name $vmName -Force
        Start-Sleep -Seconds 2
    }

    Write-Host 'Setting 4GB static memory...'
    Set-VMMemory -VMName $vmName -StartupBytes 4GB -DynamicMemoryEnabled $false

    Write-Host 'Setting 4 vCPU and nested virtualization...'
    Set-VMProcessor -VMName $vmName -Count 4
    Set-VMProcessor -VMName $vmName -ExposeVirtualizationExtensions $true

    Write-Host 'Starting VM...'
    Start-VM -Name $vmName
    Start-Sleep -Seconds 4

    Get-VM -Name $vmName | Format-List Name,State,MemoryStartup,MemoryAssigned,ProcessorCount

    Write-Host 'Opening VM console...'
    Start-Process vmconnect.exe -ArgumentList 'localhost', $vmName
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 1
}
finally {
    Stop-Transcript | Out-Null
}
