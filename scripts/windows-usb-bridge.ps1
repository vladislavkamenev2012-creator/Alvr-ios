param(
    [string]$DeviceId
)

$iproxy = Get-Command "iproxy.exe" -ErrorAction SilentlyContinue
if ($null -eq $iproxy) {
    throw "iproxy.exe was not found. Install libimobiledevice for Windows and add its tools directory to PATH."
}

$arguments = @()
if ($DeviceId) {
    $arguments += @("--udid", $DeviceId)
}
$arguments += @("9943:9943", "9944:9944")

Write-Host "Forwarding ALVR TCP ports 9943 and 9944 over the connected iPhone USB link."
Write-Host "Keep this window open while streaming. Press Ctrl+C to stop."
& $iproxy.Source @arguments

if ($LASTEXITCODE -ne 0) {
    throw "iproxy exited with code $LASTEXITCODE."
}
