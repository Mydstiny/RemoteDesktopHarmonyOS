# FreeRDP OHOS provenance

The application gitlink is commit `5a10d7b6b79a2fbc62e8eba77085cd356dc303a6`, the upstream
FreeRDP tag `3.33.0` (tag object `b4cf84109c00`), published unchanged on the
`freerdp-ohos-3.33` branch of the configured repository. The tag's PGP signature verifies against EDDSA key
`7703B333420E0AEF995EB4B3A49454A3FC909FD5`; the key was fetched from the signer's
GitHub account and has not been independently certified. The effective OHOS
source is that base plus the eighteen ordered patches under
`patches/freerdp-ohos/`, applied in numeric order. Applying the series must
produce Git tree `35b8832f69e7a3d7a24ffcc8520a178bc9b9985c`.

| Patch | Purpose |
|---|---|
| 0001 | Omit TLS SNI for IP literals |
| 0002 | Bounded dual-stack TCP racing |
| 0003 | Gateway-safe dual-stack routing; `FreeRDP_GatewayConnectHostname` is key 2111 |
| 0004 | Thread termination on OHOS, which has no `pthread_cancel` |
| 0005 | Deterministic IPv6 gateway and resolver tests |
| 0006 | Legacy-TLS compatibility, applied only at TLS security level 0 after the user agreed for that host, and per-thread handshake failure evidence |
| 0007 | Accept servers that skip licensing or omit `SEC_LICENSE_PKT`, as mstsc does; the decrypted PDU's own header decides and anomalies are kept per thread |
| 0008 | Project hardening of upstream reliable UDP multitransport |
| 0009 | Route the OHOS rdpsnd fake backend to the app's audio bridge and avoid duplicate channels |
| 0010 | Log transport failures to hilog on OHOS |
| 0011 | Refuse RDPGFX AVC surface commands that were not negotiated |
| 0012 | Keep RD Gateway channels on one peer with its IPv6 scope, fall back to the NetBIOS name when a redirected FQDN does not resolve, and run the bounded resolver on a detached thread |
| 0013 | UDP diagnostics only: classes of the dynamic channels that moved to the tunnel (graphics, audio, other, bridged static channel), milliseconds since the last valid datagram, an oversized datagram is dropped instead of ending the tunnel, and the tunnel queue byte budget is returned when the queue is cleared |
| 0014 | UDP tunnel end reason: when the tunnel ends a connection (while it is being set up, or after it was ready) the reason is kept until the next `freerdp_connect()` begins instead of being cleared with the rest of the tunnel state when the failed connection is torn down; `freerdp_connect()` then does not run its internal reconnect, which would offer UDP again, and returns the failure to the caller (`FreeRDP_MultitransportStats::lastEndReason`) |
| 0015 | Backport of upstream `341803dbd` (after 3.33.0): accept a TS_BITMAP_DATA whose bitmap is wider or taller than the rectangle it is drawn to. 3.33.0 (`343f23134`) required equal sizes and dropped the session at the first padded bitmap, which xrdp sends on the classic bitmap path (no RDPGFX); the most likely cause of the Windows Server 2008 regression in 1.2.5, not confirmed with a capture. A rectangle larger than its bitmap, or an inverted one, is still rejected. Adds upstream `TestUpdateBitmap` |
| 0016 | Bind Display Control sends to the live native DVC generation and synchronize close and send. |
| 0017 | Dispatch drive registration and removal on the owning RDPDR worker. |
| 0018 | Drain audio input capture before publishing changed stream parameters. |

The revision adds bounded dual-stack connection handling to the primary RDP
route, redirected target addresses, and RD Gateway transports. Hostname
identity used for TLS, HTTP Host and SPN stays separate from the numeric or
scoped IPv6 peer used for the socket connection. Resolution is bounded by a
process-wide worker cap; candidates are de-duplicated, family-interleaved and
raced under one absolute DNS-plus-connect deadline with cancellation. Losing
sockets are closed and the winning socket is restored to blocking mode. The
test seam proves that timeout and cancellation return without waiting for a
blocked resolver, while its late result is released exactly once. Gateway
tests bind scoped IPv6 transport routing independently from TLS, HTTP Host and
SPN identity.

Commit `44ada0fbbc` enabled the audin client channel in the ARM64 build. On
2026-12-06 an isolated build using the recorded base, all fifteen patches and
the current ARM64 options reproduced all three checked-in static libraries
byte for byte. The channel archive SHA-256 is
`a78727bc5956798f6193952284b7e99f92840cf6d5e9616f52bbcfc687ca9eaa`.

On 2026-12-07, two isolated OHOS ARM64 builds of the sixteen-patch tree with
Clang 15.0.4 produced identical SHA-256 hashes for all 28 package files. Patch
0016 changes the Display Control channel archive and exports the patched
`freerdp/client/disp.h` and `freerdp/dvc.h`. The updated channel archive
SHA-256 is `e7cb820d3a29b7f53e4e31cd9351f8dd33e5c876578579b7f65aea2dbbabbcfc`. The core FreeRDP and WinPR archives match their
prior SHA-256 hashes.

For patch 0017, two clean OHOS ARM64 builds of the seventeen-patch tree with
Clang 15.0.4 reproduced all 29 package files. The staged difference is the
RDPDR channel archive and the patched `freerdp/client/rdpdr.h` header. The
channel archive SHA-256 is `60820670f434a5d94fca1ef9fac3460bd0540a4299e07d8d0e7897f144cb1e6a`. The core FreeRDP and WinPR archives
retain their earlier bytes.

For patch 0018, two isolated OHOS ARM64 builds of the eighteen-patch tree
reproduced all 29 files. The AUDIN fix changes the channel archive; existing
public headers and core FreeRDP/WinPR bytes are preserved. SHA-256 of the
channel archive is `a97036aa30859e5db6794c53e4810465ed698d35f58169fecdab7f8f49282f52`.

The checked-in `arm64-v8a` static libraries are produced by
`scripts/build_freerdp_ohos.sh arm64`. The `x86_64` files are not maintained
(D-030): they are an archive built from the same base with patches 0001-0011,
tree `186dbba690417e043903d93e0d75887f62f9f71d`, and do not contain patches
0012 and 0013. They are checked for integrity only and do not ship. The script locks the public base revision,
requires a clean submodule, reconstructs the ordered patch series in its
isolated work directory, and rejects any patched-tree mismatch before CMake is
started. The verified tree is exported without repository metadata so the
static-library revision marker remains the established deterministic `n/a`.
The build then uses deterministic archive ordering, rejects conflict copies
and machine-specific paths, checks the generated
`FreeRDP_GatewayConnectHostname` setting, and verifies required display, drive
and RDPDR symbols. ThinLTO/IPO is disabled because OHOS Clang otherwise embeds
absolute module identifiers despite prefix-map flags.
The build also rejects WinPR archives that reference `pthread_cancel`, which
is not available in the OpenHarmony target libc.

The `arm64-v8a` artifacts recorded here were verified on 2026-11-07 by two clean
builds from different temporary roots. Their complete prebuilt trees were
byte-identical. Exact archive hashes are maintained in
`docs/compliance/THIRD_PARTY_ARTIFACTS.sha256`; changing the source revision,
channel set, toolchain or archive contents requires refreshing that inventory
and passing `scripts/tests/test_freerdp_provenance.ps1`.

## ARM64 Opus for RDP audio

The ARM64 FreeRDP DSP uses the existing fixed-point Opus 1.5.2 archive at
`libs/opus-ohos/arm64-v8a/libopus.a` (SHA-256 `1de140c3269aaa111bacdc44b697452459ecbb6a0da28d79fbc0e5b48ebd77ab`).
The three public headers in its include directory are verbatim from the Opus
1.5.2 archive with SHA-256
`65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1`.
Their hashes and the FreeRDP output hashes appear in the artifact inventory.
FreeRDP encodes captured PCM when the RDP peer negotiates Opus.

Two isolated OHOS ARM64 builds in different temporary roots reproduced all
29 package files. The core archive SHA-256 is
`677bccd8a9cb2a52300e2b9b1a795785ba7f3ef81a73004fea73fb4a003176e7`. The patched source tree,
client-channel archive and WinPR archive retain their existing hashes.

## Reliable UDP (upstream since 3.33.0)

The RDP-UDP/RDP-UDP2, TLS EMT, DVC Soft-Sync and static channel bridge code is
now upstream source, so the earlier backport into a 3.26.1-dev fork is gone.
Patch 0008 carries only the project hardening of that code. Details are in
`docs/compliance/FREERDP_UDP_BACKPORT.json`; no additional license is introduced.

Project hardening defaults UDP off, removes independent DNS resolution, bounds
queues/TLS buffers/datagrams and polling batches, limits EMT setup/Soft-Sync
progress, rejects pre-ready tunnel data and missing TCP flush barriers, and
ends a migrated connection on any tunnel failure. Its application policy only
permits explicitly selected direct TLS sessions in Debug; Release remains TCP.
The cookie is memory-only and wiped at tunnel destruction. Diagnostics expose
fixed booleans/numbers and separate UDP wire/channel bytes. The public headers
changed by the series that the app compiles against are exported beside each ABI
and precede base headers; the two diagnostics headers from patches 0006 and 0007
are not exported, because the adapter forward-declares those functions.

Dual-ABI builds and protocol/security host tests accept a candidate only. They
do not replace real Windows/HarmonyOS interoperability, fault, performance or
long-duration acceptance.

## Previous baseline

Releases built before this upgrade use public base
`dae8276ac7361b8d14f7b87d41163fe03dbb944e` (a 3.26.1-dev snapshot on the
`freerdp-ohos` branch, which stays in place and is not moved) plus the eight
patches in this repository's history before this upgrade, producing tree
`43efe2f2f3de860ca266cde34bc6d7de6029172a`. Their corresponding source remains
available from that branch and from those release tags of this repository.
