# FFmpeg OHOS provenance

- Original release source: `https://ffmpeg.org/releases/ffmpeg-8.1.2.tar.xz`
- Version: `8.1.2`
- Source SHA-256: `464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c`
- License scope: LGPL-2.1-or-later; GPL and non-free components are not enabled.
- Historical toolchain: HarmonyOS NEXT API 23 LLVM/Clang for the existing two ABI artifacts.
- Build entry point: `scripts/build_ffmpeg_softdec_ohos.sh`

The build disables programs, documentation, networking, devices,
filters, formats, swresample, autodetection and all codecs by default. It then
enables libavcodec, libavutil, libswscale and the VP8, VP9 and AV1 decoders/parsers.
The 2026-11-04 ARM64 profile additionally enables the native H.264 and HEVC
decoders/parsers; it includes no x264/x265 encoder or generation-tool library.
GPL and non-free are explicitly disabled. The artifacts are static PIC libraries.

For ARM64, assembly, inline assembly and NEON are enabled. AArch64 Advanced
SIMD is part of the target architecture and is used to restore FFmpeg's VP9
optimized decode path. For x86_64, assembly is disabled so the static archive
can be safely linked into OHOS's shared NAPI library; x86_64 remains an
emulator/scalar fallback ABI. Both targets use `-O3` and the HarmonyOS sysroot.

## ARM64 public software-format candidate, 2026-11-04

The release website timed out on this host. The same upstream 8.1.2 tag was
verified at the official FFmpeg GitHub mirror, and the ARM64 rebuild uses:

- Commit: `38b88335f99e76ed89ff3c93f877fdefce736c13`.
- Archive: `https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/38b88335f99e76ed89ff3c93f877fdefce736c13`.
- Archive SHA-256: `2ae7e42343cfffb811d15cfe98b6d005f082595fcdf034d30a4ff90cfed9f9c6`.
- Extracted file tree SHA-256: `3b13c9d57d321614aec9aa305c66f0737d70f70caa3b5ca22e061e174a11c8e0` (10,136 files, including the explicit VERSION file).
- LICENSE.md SHA-256: `2e1d16c72fd74e12063776371da757322f8b77589386532f4fd8634bde7de1af`.
- COPYING.LGPLv2.1 SHA-256: `246041b6ecf9bc32d718a62c57877c78b5eb397b6467e74ed7ae2626ab189c30`.
- Actual native SDK: API 26 / 26.0.0.105; OHOS clang 15.0.4, LLVM revision `329916b990b43824d4b7e67de911fee7a966b1c8`.

`prepare_ffmpeg_source.py` validates the archive and every extracted source
file on each reuse. The git archive has RELEASE but lacks VERSION; the
explicit VERSION=8.1.2 prevents ffbuild/version.sh from accidentally describing
the enclosing App git repository. Upstream implementation files are unchanged.
Generated configuration diagnostics use fixed path placeholders; compiler
file-prefix maps remove local source/SDK paths, and pkg-config files use
pcfiledir-relative locations. These normalizations do not change enabled codecs.

The exact normalized configure declaration, library hashes, source and SDK
identities are in `libs/ffmpeg-ohos/arm64-v8a/BUILD_METADATA.json`.
The production SoftwareDecoder selects VP8 and VP9. The bundled FFmpeg AV1
decoder requires a hardware accelerator. RustDesk uses the platform hardware
decoder for AV1 when the device exposes one. An explicit Debug format probe is
separate from accepting a production H.264/
HEVC pipeline, preserved 4:4:4/10-bit samples, rendering, HDR or throughput.
The host reference/generation FFmpeg may use GPL-enabled build tooling; those
host libraries are not linked into the App. Device results must report the
actual linked backend license and output independently.

Artifact hashes are recorded in `docs/compliance/THIRD_PARTY_ARTIFACTS.sha256`
after every rebuild. Source/flag/component/toolchain changes require fresh
source/license checks. The user's 2026-11-04 exclusion of subsequent x86_64
adaptation overrides the historical dual-rebuild rule for this increment:
only ARM64 is rebuilt, and the existing x86_64 VP8/VP9/AV1 artifacts are retained.
HAP packaging is ARM64 only (`abiFilters`, D-030). No x86_64 runtime or new
H.264/HEVC capability is inferred from these artifacts. Full release and device
matrix acceptance remain separate gates.
