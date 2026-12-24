# Windows 11 provisioning script for win11-base module
# Run manually after VM creation: powershell -ExecutionPolicy Bypass -File C:\provision.ps1

# Set static IP for network isolation
$interface = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
New-NetIPAddress -InterfaceAlias $interface.Name -IPAddress 10.248.1.10 -PrefixLength 24 -DefaultGateway 10.248.1.254
Set-DnsClientServerAddress -InterfaceAlias $interface.Name -ServerAddresses 1.1.1.1,8.8.8.8

# Install virtio drivers (required for QEMU/KVM)
# Mount virtio-win ISO and install drivers
# $drv = "D:\\viostor\\w10\\amd64"
# pnputil /add-driver $drv\\viostor.inf /install
# pnputil /add-driver $drv\\NetKVM\\amd64\\netkvm.inf /install

Write-Host "Provisioning complete. VM is ready for use."
