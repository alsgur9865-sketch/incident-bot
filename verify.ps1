# Run after start.ps1 has started the API on http://localhost:8000.
# Usage: powershell -ExecutionPolicy Bypass -File .\verify.ps1

$ErrorActionPreference = "Stop"
chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$base = "http://localhost:8000"
$script:failedSteps = [System.Collections.Generic.List[string]]::new()

function Assert-Condition {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if (-not $Condition) { throw $Message }
}

function Show-Step {
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][scriptblock]$Block
    )
    Write-Host ""
    Write-Host "================================================" -ForegroundColor Cyan
    Write-Host $Title -ForegroundColor Cyan
    Write-Host "================================================" -ForegroundColor Cyan
    try {
        & $Block
        Write-Host "[PASS] $Title" -ForegroundColor Green
    }
    catch {
        [void]$script:failedSteps.Add($Title)
        Write-Host "[FAIL] $Title" -ForegroundColor Red
        Write-Host $_ -ForegroundColor Red
    }
}

Show-Step "STEP 0 - API health check" {
    $health = Invoke-RestMethod -Uri "$base/" -Method Get -TimeoutSec 15
    Assert-Condition ($health.status -eq "ok") "API health status was not 'ok'."
    Assert-Condition ($health.chaos_mode -eq $false) "Chaos mode must start OFF."
    $health | ConvertTo-Json -Depth 5
}

Show-Step "STEP 1 - Reset counters" {
    $reset = Invoke-RestMethod -Uri "$base/stats/reset" -Method Post -TimeoutSec 15
    Assert-Condition ($reset.status -eq "reset") "Stats reset endpoint did not confirm reset."
    $reset | ConvertTo-Json -Depth 5
}

Show-Step "STEP 2 - Normal request" {
    $body = @{ message = "check sentry errors and logs in api-gateway" } | ConvertTo-Json -Compress
    $response = Invoke-RestMethod -Uri "$base/chat/tools" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 60
    Assert-Condition (-not [string]::IsNullOrWhiteSpace([string]$response.reply)) "Normal request returned an empty reply."
    Assert-Condition ($response.source -eq "live") "Normal request did not use the live gateway; received '$($response.source)'."
    Assert-Condition (@($response.tool_calls_made).Count -gt 0) "Normal request did not call any diagnostic tools."
    $response | ConvertTo-Json -Depth 10
}

Show-Step "STEP 3 - Enable chaos mode" {
    $on = Invoke-RestMethod -Uri "$base/chaos/toggle" -Method Post -TimeoutSec 15
    Assert-Condition ($on.chaos_mode -eq $true) "Chaos mode did not switch ON."
    $on | ConvertTo-Json -Depth 5
}

Show-Step "STEP 4 - Request while chaos mode is ON" {
    $body = @{ message = "check recent commits for the api-gateway service" } | ConvertTo-Json -Compress
    $response = Invoke-RestMethod -Uri "$base/chat/tools" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 30
    Assert-Condition (@("cache", "graceful") -contains [string]$response.source) "Expected cache or graceful fallback, received '$($response.source)'."
    Assert-Condition (-not [string]::IsNullOrWhiteSpace([string]$response.reply)) "Fallback returned an empty reply."
    $response | ConvertTo-Json -Depth 10
}

Show-Step "STEP 5 - Disable chaos mode explicitly" {
    $body = @{ on = $false } | ConvertTo-Json -Compress
    $off = Invoke-RestMethod -Uri "$base/chaos/toggle" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 15
    Assert-Condition ($off.chaos_mode -eq $false) "Chaos mode did not switch OFF."
    $off | ConvertTo-Json -Depth 5
}

Show-Step "STEP 6 - Final resilience counters" {
    $stats = Invoke-RestMethod -Uri "$base/stats" -Method Get -TimeoutSec 15
    Assert-Condition ($stats.user_dropped_count -eq 0) "Expected user_dropped_count=0, received '$($stats.user_dropped_count)'."
    $stats | ConvertTo-Json -Depth 5
}

Write-Host ""
if ($script:failedSteps.Count -gt 0) {
    Write-Host "Verification failed: $($script:failedSteps.Count) step(s)." -ForegroundColor Red
    $script:failedSteps | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "All 7 verification steps passed." -ForegroundColor Green
exit 0
