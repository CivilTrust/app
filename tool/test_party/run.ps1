# Build and start the "Bên thử" Web page (party without a CCCD).
# Usage (from the app folder):
#   .\tool\test_party\run.ps1                 # build + start on http://localhost:8795
#   .\tool\test_party\run.ps1 -SkipBuild      # start again without rebuilding
#   .\tool\test_party\run.ps1 -RegistryContract 0x... -BatchSigner 0x...
param(
  [switch]$SkipBuild,
  [int]$Port = 8795,
  [string]$CoordinatorUpstream = "https://civiltrust-app.cdzungx.workers.dev/coordinator",
  [string]$NotaryUpstream = "https://civiltrust-service.cdzungx.workers.dev",
  [string]$RegistryContract = "",
  [string]$BatchSigner = ""
)
$ErrorActionPreference = "Stop"
$app = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $app

if (-not $SkipBuild) {
  $defines = @(
    "--dart-define=COORDINATOR_URL=/coordinator",
    "--dart-define=NOTARY_URL=/notary",
    "--dart-define=IDENTITY_MODE=mock",
    "--dart-define=APP_ENV=local"
  )
  if ($RegistryContract) { $defines += "--dart-define=REGISTRY_CONTRACT=$RegistryContract" }
  if ($BatchSigner) { $defines += "--dart-define=SCT_BATCH_SIGNER=$BatchSigner" }
  flutter build web -t lib/main_test_party.dart -o build/web-test-party @defines
  if ($LASTEXITCODE -ne 0) { throw "flutter build web thất bại" }
}

$env:PORT = "$Port"
$env:COORDINATOR_UPSTREAM = $CoordinatorUpstream
$env:NOTARY_UPSTREAM = $NotaryUpstream
node tool/test_party/server.mjs
