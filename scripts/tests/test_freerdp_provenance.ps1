$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$expectedBaseRevision = '5a10d7b6b79a2fbc62e8eba77085cd356dc303a6'
$expectedPatchedTree = '35b8832f69e7a3d7a24ffcc8520a178bc9b9985c'
$expectedVersion = "$expectedBaseRevision+tree.$expectedPatchedTree"
$expectedPatchSha256 = [ordered]@{
  'patches/freerdp-ohos/0001-fix-omit-TLS-SNI-for-IP-literals.patch' = '6ef7d1489b04c813ed6667b680e81b63356c063d7efbdc419a417f32d9f7c7ad'
  'patches/freerdp-ohos/0002-Add-bounded-dual-stack-TCP-racing.patch' = 'ffa466989cad70273f1bc4f42bd1280bb1c552fe0164db5c6ba89937cfe48eb2'
  'patches/freerdp-ohos/0003-Add-gateway-safe-dual-stack-routing.patch' = 'fe0cb43faa369179532a75f2e4c8e123a6d4ec970f8d5ecf856c356872b2dbf0'
  'patches/freerdp-ohos/0004-Fix-thread-termination-on-OHOS.patch' = 'f4550ce49c122808726bece75c26608850aef21a3de7d97fbc124941411764c1'
  'patches/freerdp-ohos/0005-Add-deterministic-IPv6-gateway-and-resolver-tests.patch' = 'a69ad66b8e494a936d52f5a6069a7432a52227a49851990dcfe6c20c83053f67'
  'patches/freerdp-ohos/0006-Add-legacy-TLS-compatibility-and-handshake-evidence.patch' = '83d4a586fb5a07e6b552cafd8bcefde31365ac0a549ec82304d82cc6c843718d'
  'patches/freerdp-ohos/0007-Accept-servers-that-skip-licensing-or-omit-the-licensing-flag.patch' = 'eefdd7e0663583edae7e7e63e16345a07adecdcfc919bae0787fc05d092d0512'
  'patches/freerdp-ohos/0008-Harden-upstream-reliable-UDP-multitransport.patch' = 'e81f622d5f7dd0c8314314c19d0e5cc1d0e36daee5e0e9f6e24a355fc3de02f7'
  'patches/freerdp-ohos/0009-Route-OHOS-rdpsnd-fake-backend-and-avoid-duplicate-channels.patch' = '68093e4d67b8cd084d5f8ae8a37c8554f2cf2517e0b28b57a5729fd681a796e4'
  'patches/freerdp-ohos/0010-Log-transport-failures-to-hilog-on-OHOS.patch' = '4f858ab24cf7b7fbe3f4560fcdccd6ae0f9e662768d7207dc4755eb1ff02eca5'
  'patches/freerdp-ohos/0011-Refuse-RDPGFX-AVC-surface-commands-that-were-not-negotiated.patch' = 'd136edfd3cc94166f24bf8235197def5edc3237aace4cf94442df29c28d69bd4'
  'patches/freerdp-ohos/0012-Keep-gateway-channels-on-one-peer-and-fall-back-to-NetBIOS.patch' = 'a56d5f3a7534da71bdb6a0cf251ddc860137e0dd8257125716ae35ab4c713dbf'
  'patches/freerdp-ohos/0013-Report-UDP-channel-classes-and-silence-and-bound-tunnel-input.patch' = '7c78f955b1b7541c8ba8964833827390bb4527b58a439732e2417227fd7bb0fa'
  'patches/freerdp-ohos/0014-Keep-the-UDP-tunnel-end-reason-past-the-failed-connect-and-skip-the-UDP-reconnect.patch' = 'baa75852e7eb41ce782e3f16b64da04fa3cd5ce84d19ca0731364911429ad46a'
  'patches/freerdp-ohos/0015-Accept-a-bitmap-wider-than-its-rectangle.patch' = '828629b6455023f5c783f882a9269cd01aaac73b6b5526626b93d416e0264a97'
  'patches/freerdp-ohos/0016-Serialize-DISP-writes-with-DVC-channel-retirement.patch' = '1736c4c9c08ad63894f18ab09b3dacb03eae53f8001c17c96aaef858d91f21f6'
  'patches/freerdp-ohos/0017-Dispatch-RDPDR-device-work-on-its-channel-worker.patch' = '576e58f424d6a7d605c559760062676ec5be83036fbe19825d60da77310a8530'
  'patches/freerdp-ohos/0018-Drain-AUDIN-capture-before-publishing-format-changes.patch' = '807ecb449ef8fbdf0cce9f62df179dd9ff2b906a3b658b373c0303526e16ba2c'
}
$patches = @($expectedPatchSha256.Keys)

function Get-NormalizedTextSha256([string]$Path) {
  $text = [IO.File]::ReadAllText($Path)
  $normalized = $text.Replace("`r`n", "`n").Replace("`r", "`n")
  $bytes = [Text.UTF8Encoding]::new($false).GetBytes($normalized)
  $stream = [IO.MemoryStream]::new($bytes, $false)
  try {
    return (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
  } finally {
    $stream.Dispose()
  }
}
$modules = Join-Path $repo '.gitmodules'
$url = (& git config -f $modules --get submodule.freerdp.url).Trim()
$branch = (& git config -f $modules --get submodule.freerdp.branch).Trim()
if ($url -ne 'https://github.com/Mydstiny/RemoteDesktopHarmonyOS.git') {
  throw "FreeRDP submodule source is not the public repository: $url"
}
if ($branch -ne 'freerdp-ohos-3.33') {
  throw "FreeRDP submodule branch is not locked to freerdp-ohos-3.33: $branch"
}
$sourceRevision = (& git -C (Join-Path $repo 'freerdp') rev-parse HEAD).Trim()
if ($sourceRevision -ne $expectedBaseRevision) {
  throw "FreeRDP source revision mismatch: $sourceRevision"
}
$indexedGitlink = (& git -C $repo ls-files --stage -- freerdp).Trim()
if (-not $indexedGitlink.StartsWith("160000 $expectedBaseRevision ")) {
  throw "FreeRDP gitlink is not locked to public base $expectedBaseRevision"
}
$sourceStatus = @(& git -C (Join-Path $repo 'freerdp') status --porcelain)
if ($sourceStatus.Count -ne 0) {
  throw 'FreeRDP source worktree is dirty; artifacts cannot be attributed to one revision.'
}
foreach ($relative in $patches) {
  $path = Join-Path $repo $relative
  if (-not (Test-Path $path -PathType Leaf)) {
    throw "FreeRDP patch is missing: $relative"
  }
  if ((Get-NormalizedTextSha256 $path) -ne $expectedPatchSha256[$relative]) {
    throw "FreeRDP patch hash mismatch: $relative"
  }
}
$verificationRoot = Join-Path ([IO.Path]::GetTempPath()) (
  'remotedesk-freerdp-provenance-' + [Guid]::NewGuid().ToString('N'))
try {
  & git clone --quiet --no-checkout (Join-Path $repo 'freerdp') $verificationRoot
  if ($LASTEXITCODE -ne 0) { throw 'Unable to clone the pinned FreeRDP base for patch verification.' }
  & git -C $verificationRoot checkout --quiet --detach $expectedBaseRevision
  if ($LASTEXITCODE -ne 0) { throw 'Unable to check out the pinned FreeRDP public base.' }
  foreach ($relative in $patches) {
    & git -C $verificationRoot apply --index --whitespace=error-all (Join-Path $repo $relative)
    if ($LASTEXITCODE -ne 0) { throw "Unable to apply FreeRDP patch: $relative" }
  }
  # The patched public headers must be exported, rather than compiling the app
  # against a stale base-only DVC/settings ABI.
  $headers = [ordered]@{
    'include/freerdp/multitransport.h' = 'include/freerdp/multitransport.h'
    'include/freerdp/channels/channels.h' = 'include/freerdp/channels/channels.h'
    'include/freerdp/client/drdynvc.h' = 'include/freerdp/client/drdynvc.h'
    'include/freerdp/client/disp.h' = 'include/freerdp/client/disp.h'
    'include/freerdp/dvc.h' = 'include/freerdp/dvc.h'
    'include/freerdp/client/rdpdr.h' = 'include/freerdp/client/rdpdr.h'
    'include/freerdp/settings_types_private.h' = 'include/freerdp/settings_types_private.h'
    'winpr/include/winpr/wtypes.h' = 'winpr/include/winpr/wtypes.h'
  }
  foreach ($relative in $headers.Keys) {
    $sourceHeader = Join-Path $verificationRoot $relative
    # The x86_64 archive is frozen at patches 0001-0011 (D-030): it is checked for integrity only, so its
    # exported headers are not expected to follow later patches.
    foreach ($arch in @('arm64-v8a')) {
      $exported = Join-Path $repo ("libs/freerdp-ohos/$arch/" + $headers[$relative])
      if (-not (Test-Path $exported) -or
          (Get-NormalizedTextSha256 $sourceHeader) -ne (Get-NormalizedTextSha256 $exported)) {
        throw "FreeRDP patched public header is missing or stale: $exported"
      }
    }
  }
  $actualPatchedTree = (& git -C $verificationRoot write-tree).Trim()
  if ($LASTEXITCODE -ne 0 -or $actualPatchedTree -ne $expectedPatchedTree) {
    throw "FreeRDP patched tree mismatch: $actualPatchedTree"
  }
} finally {
  if (Test-Path $verificationRoot) {
    Remove-Item -LiteralPath $verificationRoot -Recurse -Force
  }
}
$expectedArtifacts = @{
  'libs/freerdp-ohos/arm64-v8a/libfreerdp3.a' = '677bccd8a9cb2a52300e2b9b1a795785ba7f3ef81a73004fea73fb4a003176e7'
  'libs/freerdp-ohos/arm64-v8a/libfreerdp-client-channels.a' = 'a97036aa30859e5db6794c53e4810465ed698d35f58169fecdab7f8f49282f52'
  'libs/freerdp-ohos/arm64-v8a/libwinpr3.a' = '455e264537576cab1158619ffeaaca61f435f0f1252373c3f0ce244144cd53b5'
  'libs/freerdp-ohos/x86_64/libfreerdp3.a' = 'a85e4c2b514f10577e3e6f2d4db81b5ec801e81b46e2648a717cce200cf3091e'
  'libs/freerdp-ohos/x86_64/libfreerdp-client-channels.a' = 'e144f89b3be928ba2857d06e4579c2f6997aec54e85229fd6b2e6f837e138c79'
  'libs/freerdp-ohos/x86_64/libwinpr3.a' = '6fee1bb4d27d4d885794796c57962b124bc6d9006e363f9ba5fe54cd1aac8b8d'
}
$inventory = Get-Content (Join-Path $repo 'docs/compliance/THIRD_PARTY_ARTIFACTS.sha256')
$forbiddenPathMarkers = @(
  $repo.Replace('\', '/'),
  '/Users/',
  'C:/Users/',
  'C:\Users\',
  'RemoteDeskHarmonyOS',
  'remotedesk-freerdp-ohos.'
)
foreach ($relative in $expectedArtifacts.Keys) {
  $path = Join-Path $repo $relative
  if (-not (Test-Path $path -PathType Leaf)) {
    throw "FreeRDP prebuilt artifact is missing: $relative"
  }
  $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actual -ne $expectedArtifacts[$relative]) {
    throw "FreeRDP prebuilt artifact hash mismatch: $relative"
  }
  $inventoryEntry = "$($expectedArtifacts[$relative]) *$relative"
  if ($inventory -notcontains $inventoryEntry) {
    throw "FreeRDP artifact inventory mismatch: $relative"
  }
  $archiveText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path))
  foreach ($marker in $forbiddenPathMarkers) {
    if ($archiveText.Contains($marker)) {
      throw "FreeRDP artifact contains a machine-specific path marker '$marker': $relative"
    }
  }
  if ($relative -eq 'libs/freerdp-ohos/arm64-v8a/libfreerdp3.a' -and
      -not $archiveText.Contains('opus_encode')) {
    throw 'The ARM64 FreeRDP core has no Opus encoder reference.'
  }
  if ($relative -eq 'libs/freerdp-ohos/arm64-v8a/libfreerdp-client-channels.a') {
    foreach ($symbol in @('freerdp_disp_get_channel_generation', 'freerdp_disp_send_monitor_layout_for_generation', 'freerdp_rdpdr_post_device_work')) {
      if (-not $archiveText.Contains($symbol)) {
        throw "FreeRDP ARM64 Display Control artifact is missing $symbol."
      }
    }
  }
  if ($relative.EndsWith('/libwinpr3.a') -and $archiveText.Contains('pthread_cancel')) {
    throw "FreeRDP WinPR artifact references unsupported OHOS symbol pthread_cancel: $relative"
  }
}
foreach ($arch in @('arm64-v8a', 'x86_64')) {
  $config = Join-Path $repo "libs/freerdp-ohos/$arch/include/freerdp/config.h"
  if ($arch -eq 'arm64-v8a' -and (Get-Content -Raw $config) -notmatch '(?m)^#define WITH_OPUS\s*$') {
    throw 'ARM64 FreeRDP Opus was not compiled.'
  }
  if ((Get-Content -Raw $config) -notmatch '(?m)^#define WITH_RDPEUDP\s*$') {
    throw "FreeRDP reliable UDP was not compiled for $arch"
  }
  if ((Get-Content -Raw $config) -notmatch '(?m)^#define CHANNEL_DISP_CLIENT\s*$') {
    throw "FreeRDP Display Control client is not enabled for $arch"
  }
  if ((Get-Content -Raw $config) -notmatch '(?m)^#define CHANNEL_DRIVE_CLIENT\s*$') {
    throw "FreeRDP drive client is not enabled for $arch"
  }
  $settingsKeys = Join-Path $repo "libs/freerdp-ohos/$arch/include/freerdp/settings_keys.h"
  if ((Get-Content -Raw $settingsKeys) -notmatch '(?m)^\s*FreeRDP_GatewayConnectHostname = 2111,\s*$') {
    throw "FreeRDP gateway connect-host setting is missing for $arch"
  }
}

$sbom = Get-Content -Raw (Join-Path $repo 'docs/compliance/SBOM.spdx.json') |
  ConvertFrom-Json
$freerdpPackages = @($sbom.packages | Where-Object {
  $_.SPDXID -eq 'SPDXRef-Native-FreeRDP-WinPR'
})
if ($freerdpPackages.Count -ne 1 -or
    $freerdpPackages[0].name -ne 'FreeRDP-WinPR' -or
    $freerdpPackages[0].versionInfo -ne $expectedVersion -or
    $freerdpPackages[0].downloadLocation -ne 'https://github.com/Mydstiny/RemoteDesktopHarmonyOS' -or
    $freerdpPackages[0].licenseDeclared -ne 'Apache-2.0' -or
    $freerdpPackages[0].licenseConcluded -ne 'Apache-2.0') {
  throw 'FreeRDP SBOM package metadata is missing or stale.'
}

$sourceOffer = Get-Content -Raw (Join-Path $repo 'docs/compliance/SOURCE_OFFER.md')
foreach ($expectedSourceOfferValue in @(
  $expectedBaseRevision,
  $expectedPatchedTree,
  'patches/freerdp-ohos/',
  'docs/compliance/FREERDP_OHOS_PROVENANCE.md'
)) {
  if (-not $sourceOffer.Contains($expectedSourceOfferValue)) {
    throw "FreeRDP source offer is missing '$expectedSourceOfferValue'."
  }
}

$thirdPartyNotices = Get-Content -Raw (Join-Path $repo 'THIRD_PARTY_NOTICES.md')
foreach ($expectedNoticeValue in @(
  $expectedBaseRevision,
  $expectedPatchedTree,
  'patches/freerdp-ohos/'
)) {
  if (-not $thirdPartyNotices.Contains($expectedNoticeValue)) {
    throw "FreeRDP third-party notice is missing '$expectedNoticeValue'."
  }
}

$manifestSchema = Get-Content -Raw (
  Join-Path $repo 'docs/compliance/RELEASE_MANIFEST.schema.json') | ConvertFrom-Json
$manifestRequired = @($manifestSchema.required)
$manifestProperties = @($manifestSchema.properties.PSObject.Properties.Name)
$freerdpManifestFields = @(
  'freerdpSubmoduleCommit',
  'freerdpPatchedTree',
  'freerdpPatchSha256'
)
foreach ($field in $freerdpManifestFields) {
  if ($manifestRequired -notcontains $field -or $manifestProperties -notcontains $field) {
    throw "Release manifest schema does not require FreeRDP field '$field'."
  }
}
if ($manifestSchema.properties.freerdpSubmoduleCommit.pattern -ne '^[0-9a-f]{40}$' -or
    $manifestSchema.properties.freerdpPatchedTree.pattern -ne '^[0-9a-f]{40}$' -or
    $manifestSchema.properties.freerdpPatchSha256.minItems -ne 18 -or
    $manifestSchema.properties.freerdpPatchSha256.maxItems -ne 18 -or
    $manifestSchema.properties.freerdpPatchSha256.items.pattern -ne '^[0-9a-f]{64}$') {
  throw 'Release manifest FreeRDP field constraints are incomplete or stale.'
}

$manifestExample = Get-Content -Raw (
  Join-Path $repo 'docs/compliance/RELEASE_MANIFEST.example.json') | ConvertFrom-Json
if ($manifestExample.freerdpSubmoduleCommit -ne $expectedBaseRevision -or
    $manifestExample.freerdpPatchedTree -ne $expectedPatchedTree -or
    @($manifestExample.freerdpPatchSha256).Count -ne $patches.Count) {
  throw 'Release manifest example FreeRDP provenance is incomplete or stale.'
}
for ($index = 0; $index -lt $patches.Count; $index++) {
  if ($manifestExample.freerdpPatchSha256[$index] -ne
      $expectedPatchSha256[$patches[$index]]) {
    throw "Release manifest example FreeRDP patch hash mismatch at index $index."
  }
}
Write-Host 'FreeRDP public base + patch provenance test passed.'
