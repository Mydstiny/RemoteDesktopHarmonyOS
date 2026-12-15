param([string]$RepositoryRoot = (Join-Path $PSScriptRoot '..'))

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path $RepositoryRoot).Path
$output = Join-Path $root 'docs/compliance/THIRD_PARTY_ARTIFACTS.sha256'
$files = @(
  Get-ChildItem (Join-Path $root 'libs') -Recurse -File |
    Where-Object { $_.Extension -in @('.a', '.so', '.lib', '.dll') }
)
$files += @(
  Get-Item (Join-Path $root 'rustdesk_vendor/libs/hbb_common/protos/message.proto')
  Get-Item (Join-Path $root 'rustdesk_vendor/libs/hbb_common/protos/rendezvous.proto')
  Get-Item (Join-Path $root 'libs/libssh2/source/libssh2-1.11.1.tar.gz')
  Get-Item (Join-Path $root 'libs/libssh2/install/arm64-v8a/BUILD_METADATA.json')
  Get-Item (Join-Path $root 'libs/libssh2/install/include/libssh2*.h')
  Get-Item (Join-Path $root 'libs/libssh2/install/share/doc/libssh2/COPYING')
  Get-Item (Join-Path $root 'scripts/patches/libssh2/0001-openssl-ecdsa-allocator-ownership.patch')
)
$moonlightVendorRoot = Join-Path $root 'entry/src/main/cpp/moonlight/upstream/moonlight-common-c'
if (Test-Path $moonlightVendorRoot) {
  $files += @(Get-ChildItem $moonlightVendorRoot -Recurse -File)
}
$totpAssetRoot = Join-Path $root 'entry/src/main/resources/rawfile/totp-brands'
if (Test-Path $totpAssetRoot) {
  $files += @(Get-ChildItem $totpAssetRoot -Recurse -File)
}
foreach ($relative in @('docs/compliance/totp_brand_manifest.json', 'entry/src/main/resources/rawfile/totp_brand_runtime.json')) {
  $totpManifest = Join-Path $root $relative
  if (Test-Path $totpManifest) { $files += @(Get-Item $totpManifest) }
}
$lines = foreach ($file in ($files | Sort-Object FullName -Unique)) {
  $relative = $file.FullName.Substring($root.Length + 1).Replace('\', '/')
  $hash = (Get-FileHash $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
  "$hash *$relative"
}
[IO.File]::WriteAllLines($output, $lines, [Text.UTF8Encoding]::new($false))
Write-Host "Wrote $($lines.Count) artifact hashes to $output"
