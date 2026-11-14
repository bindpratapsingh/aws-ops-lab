param([string]$Url = "http://<ELASTIC_IP>/")
$timer = [Diagnostics.Stopwatch]::StartNew()
try {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10
    "{0} -> {1} in {2} ms" -f $Url, $r.StatusCode, $timer.ElapsedMilliseconds
} catch {
    "{0} -> FAILED: {1}" -f $Url, $_.Exception.Message
    exit 1
}
Test-NetConnection ([Uri]$Url).Host -Port 80 | Select-Object TcpTestSucceeded
