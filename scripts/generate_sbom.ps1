param([string]$RepositoryRoot = (Join-Path $PSScriptRoot '..'))

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path $RepositoryRoot).Path
$appVersion = [string]((Get-Content -Raw (Join-Path $root 'AppScope/app.json5') | ConvertFrom-Json).app.versionName)
if ($appVersion -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { throw 'Invalid application version in AppScope/app.json5.' }
$metadataJson = & cargo metadata --format-version 1 --locked --filter-platform aarch64-unknown-linux-ohos `
  --manifest-path (Join-Path $root 'rustdesk_ffi/Cargo.toml')
if ($LASTEXITCODE -ne 0) { throw 'cargo metadata failed.' }
$metadata = $metadataJson | ConvertFrom-Json
$commit = (& git -C $root rev-parse HEAD).Trim()
$output = Join-Path $root 'docs/compliance/SBOM.spdx.json'
$kcpSysPackageId = 'SPDXRef-Cargo-kcp-sys-0.1.0'
$bundledKcpPackageId = 'SPDXRef-Native-skywind3000-KCP'
$managedKcpRelationshipKeys = @(
  "SPDXRef-Package-RemoteDeskHarmonyOS|DEPENDS_ON|$kcpSysPackageId",
  "$kcpSysPackageId|CONTAINS|$bundledKcpPackageId"
)

# Asset/vendor workflows append file-level SPDX records after the Cargo/native
# base is generated. Preserve those explicitly managed package/file records so
# refreshing Cargo dependencies cannot silently erase their provenance.
$preservedPackages = @()
$preservedFiles = @()
$preservedRelationships = @()
$preservedLicenseInfos = @()
if (Test-Path $output -PathType Leaf) {
  $existing = Get-Content -Raw $output | ConvertFrom-Json
  $preservedPackages = @($existing.packages | Where-Object {
    $_.SPDXID -like 'SPDXRef-Package-*' -and
    $_.SPDXID -ne 'SPDXRef-Package-RemoteDeskHarmonyOS'
  })
  $preservedFiles = @($existing.files)
  if ($existing.PSObject.Properties.Name -contains 'hasExtractedLicensingInfos') {
    $preservedLicenseInfos = @($existing.hasExtractedLicensingInfos)
  }
  $preservedRelationships = @($existing.relationships | Where-Object {
    $key = "$($_.spdxElementId)|$($_.relationshipType)|$($_.relatedSpdxElement)"
    $managedKcpRelationshipKeys -notcontains $key
  })
}

$packages = [System.Collections.Generic.List[object]]::new()
$packages.Add([ordered]@{
  name = 'RemoteDeskHarmonyOS'
  SPDXID = 'SPDXRef-Package-RemoteDeskHarmonyOS'
  versionInfo = $appVersion
  downloadLocation = 'https://github.com/Mydstiny/RemoteDesktopHarmonyOS'
  filesAnalyzed = $false
  licenseConcluded = 'AGPL-3.0-or-later'
  licenseDeclared = 'AGPL-3.0-or-later'
  copyrightText = 'Copyright 2026 Li Jiong and contributors'
})
foreach ($package in ($metadata.packages | Sort-Object name, version)) {
  if ([string]::IsNullOrWhiteSpace($package.license)) {
    throw "Cargo package has no declared license: $($package.name) $($package.version)"
  }
  $safe = ($package.name + '-' + $package.version) -replace '[^A-Za-z0-9.-]', '-'
  $packages.Add([ordered]@{
    name = $package.name
    SPDXID = "SPDXRef-Cargo-$safe"
    versionInfo = [string]$package.version
    downloadLocation = if ($package.source) { [string]$package.source } else { 'NOASSERTION' }
    filesAnalyzed = $false
    licenseConcluded = [string]$package.license
    licenseDeclared = [string]$package.license
    copyrightText = 'NOASSERTION'
  })
}
$cargoIds = [System.Collections.Generic.HashSet[string]]::new()
foreach ($package in $packages) { [void]$cargoIds.Add($package.SPDXID) }
$native = @(
  @('RustDesk-protocol','93d064a9b0eb58ab94db88ff727a877ef773c0d8','AGPL-3.0','https://github.com/rustdesk/rustdesk'),
  @('FreeRDP-WinPR','5a10d7b6b79a2fbc62e8eba77085cd356dc303a6+tree.35b8832f69e7a3d7a24ffcc8520a178bc9b9985c','Apache-2.0','https://github.com/Mydstiny/RemoteDesktopHarmonyOS'),
  @('OpenSSL','bundled-ohos','Apache-2.0','https://www.openssl.org/'),
  @('FFmpeg','8.1.2','LGPL-2.1-or-later','https://github.com/FFmpeg/FFmpeg'),
  @('libssh2','1.11.1','BSD-3-Clause','https://www.libssh2.org/'),
  @('Mbed-TLS','bundled-ohos','Apache-2.0','https://github.com/Mbed-TLS/mbedtls'),
  @('Opus','bundled-ohos-fixed-point','BSD-3-Clause','https://opus-codec.org/'),
  @('skywind3000-KCP','7f9805887b0909c52c825925f123e7a84da37167','MIT','https://github.com/skywind3000/kcp'),
  @('zlib','platform-system','Zlib','https://zlib.net/'),
  @('Huawei-AGConnect-Auth','1.0.2','LicenseRef-Huawei-AGConnect','https://developer.huawei.com/')
)
foreach ($item in $native) {
  $id = ($item[0] -replace '[^A-Za-z0-9.-]', '-')
  $nativePackage = [ordered]@{
    name = $item[0]; SPDXID = "SPDXRef-Native-$id"; versionInfo = $item[1]
    downloadLocation = $item[3]; filesAnalyzed = $false
    licenseConcluded = $item[2]; licenseDeclared = $item[2]
    copyrightText = 'See THIRD_PARTY_NOTICES.md'
  }
  if ($item[0] -eq 'FFmpeg') {
    $nativePackage.comment = 'ARM64 source commit 38b88335f99e76ed89ff3c93f877fdefce736c13 and archive SHA-256 2ae7e42343cfffb811d15cfe98b6d005f082595fcdf034d30a4ff90cfed9f9c6; retained x86_64 profile uses the original 8.1.2 release archive. Per-ABI profiles and identities: docs/compliance/FFMPEG_OHOS_PROVENANCE.md and BUILD_METADATA.json. Codec runtime/production acceptance is separate.'
  }
  $packages.Add($nativePackage)
}
foreach ($package in $preservedPackages) {
  $packages.Add($package)
}
$relationships = [System.Collections.Generic.List[object]]::new()
foreach ($relationship in $preservedRelationships) {
  $relationships.Add($relationship)
}
$relationships.Add([ordered]@{
  spdxElementId = 'SPDXRef-Package-RemoteDeskHarmonyOS'
  relationshipType = 'DEPENDS_ON'
  relatedSpdxElement = $kcpSysPackageId
})
$relationships.Add([ordered]@{
  spdxElementId = $kcpSysPackageId
  relationshipType = 'CONTAINS'
  relatedSpdxElement = $bundledKcpPackageId
})
$document = [ordered]@{
  spdxVersion = 'SPDX-2.3'
  dataLicense = 'CC0-1.0'
  SPDXID = 'SPDXRef-DOCUMENT'
  name = "RemoteDeskHarmonyOS-$commit"
  documentNamespace = "https://github.com/Mydstiny/RemoteDesktopHarmonyOS/spdx/$commit"
  creationInfo = [ordered]@{
    created = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    creators = @('Tool: scripts/generate_sbom.ps1', 'Organization: RemoteDeskHarmonyOS')
  }
  packages = $packages
  files = $preservedFiles
  relationships = $relationships
  hasExtractedLicensingInfos = $preservedLicenseInfos
}
$json = $document | ConvertTo-Json -Depth 12
[IO.File]::WriteAllText($output, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
Write-Host "Wrote SPDX SBOM with $($packages.Count) packages to $output"
