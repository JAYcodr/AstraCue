param([string]$Name = "AstraCue-Tauri")
$ErrorActionPreference = "Stop"
Push-Location "$PSScriptRoot/../.."
try {
    $out = "$PWD/build/$Name"
    $env:CARGO_TARGET_DIR = "$PWD/build/target"
    if (Test-Path build/cargo/bin/cargo.exe) {
        $env:CARGO_HOME = "$PWD/build/cargo"
        $env:RUSTUP_HOME = "$PWD/build/rustup"
        $env:Path = "$env:CARGO_HOME/bin;$env:Path"
    }
    $env:GOCACHE = "$PWD/build/cache"
    $go = if (Test-Path build/go/bin/go.exe) { "$PWD/build/go/bin/go.exe" } else { "go" }
    New-Item -Force -ItemType Directory "$out/bin","$out/Resources/bank" | Out-Null
    foreach ($line in Get-Content data/SHA256SUMS) {
        $hash,$name=$line -split "  "
        if ($name -eq "samples.jsonl") { continue }
        $bytes=[IO.File]::ReadAllBytes("$PWD/data/$name")
        if ($name -eq "unified_bank.json") {
            $bytes=[Text.Encoding]::UTF8.GetBytes([Text.Encoding]::UTF8.GetString($bytes).Replace("`r`n","`n"))
        }
        [IO.File]::WriteAllBytes("$out/Resources/bank/$name",$bytes)
        if ((Get-FileHash "$out/Resources/bank/$name").Hash -ne $hash) { throw "Invalid bank: $name" }
    }
    Copy-Item data/LICENSE "$out/Resources/bank"
    Copy-Item native/Tauri/ui/OFL.txt $out
    & $go build -mod=vendor -buildvcs=false -o "$out/bin/astra-check.exe" ./cmd/astra-check
    if ($LASTEXITCODE) { throw "Go build failed" }
    cargo build --locked --release --manifest-path native/Tauri/Cargo.toml
    if ($LASTEXITCODE) { throw "Tauri build failed" }
    Copy-Item "$env:CARGO_TARGET_DIR/release/astracue.exe" "$out/AstraCue.exe" -Force
    Compress-Archive -Path $out -DestinationPath "$out.zip" -Force
} finally { Pop-Location }
