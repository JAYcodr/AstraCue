$ErrorActionPreference = "Stop"
Push-Location "$PSScriptRoot/../.."
try {
    $env:DOTNET_CLI_HOME = "$PWD/build"
    $env:GOCACHE = "$PWD/build/cache"
    $go = if (Test-Path build/go/bin/go.exe) { "$PWD/build/go/bin/go.exe" } else { "go" }
    & $go test -mod=vendor ./cmd/...
    if ($LASTEXITCODE) { throw "Go tests failed" }
    & $go build -mod=vendor -buildvcs=false -o build/Windows/bin/astra-check.exe ./cmd/astra-check
    if ($LASTEXITCODE) { throw "Go build failed" }
    dotnet publish native/Windows -c Release -o build/Windows --nologo
    if ($LASTEXITCODE) { throw "Publish failed" }
    dotnet build/Windows/AstraCue.dll --self-test
    if ($LASTEXITCODE) { throw "Self-test failed ($LASTEXITCODE)" }
    Write-Output "Verified build/Windows/AstraCue.exe"
} finally { Pop-Location }
