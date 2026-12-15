# VNC JPEG provenance

The runtime JPEG backend is libjpeg-turbo **3.2.1**, revision
`7b4993786d856cbccabfc0ed2f923ba000e326cc`. Its original release archive,
detached signature and public signing key are retained in `libs/jpeg-turbo-source/`.
The archive SHA-256 is `c27ad72a68da151177929aa969ae773a2da5ac2af9ce946079314fdac8cece7f`.
The maintainer verified the official signature against primary fingerprint
`0338C8D8D9FDA62CF9C421BD7EC2DBB6F4DBF434` in an isolated keyring; no global trust
setting was changed. The [vendor signing policy](https://libjpeg-turbo.org/Downloads/DigitalSignatures)
and [release](https://github.com/libjpeg-turbo/libjpeg-turbo/releases/tag/3.2.1)
are primary references. No absence-of-vulnerabilities claim is implied.

The same signed archive contains **libspng 0.7.4** and a private **zlib 1.3.2**.
The static archive includes those objects; the private zlib uses `z_` symbols.
The existing Tight/ZRLE system zlib remains a separate dependency. The original
BSD/IJG/Zlib/PNG notices are retained unmodified in each ABI directory and in the
HAP's `rawfile/vnc-jpeg-notices.txt`. The IJG acknowledgement is also in `NOTICE`.
Source-only test images retain the original MIT/ICC notices inside the archive
and the shipped notice text; they are not linked as runtime image profiles.

`scripts/build_vnc_jpeg.py` checks the pinned archive/signing-material hashes,
rejects unsafe extraction members and requires a fresh isolated workspace. It
does not download inputs. Native builds use C99, static PIC, SIMD required,
function/data sections and no LTO/tools/tests/Java/JNA. File-prefix maps and the
locked commit's `SOURCE_DATE_EPOCH` normalize ARM64 build inputs. An independent
ARM64 rebuild reproduced the retained archive byte for byte (SHA-256
`f0b20279d6b7934d03983ef9d1ed84b8f2b034591b9db4a9759fae447c4684dd`).
Every shipped output is covered by its ABI manifest; compiler/toolchain/SDK
identities and the x86 NASM version/hash are retained. The NASM host executable
is not shipped or installed globally by this workflow.

The user excluded further x86_64 simulator adaptation on 2026-11-04. The existing
x86_64 candidate and its integrity/provenance records are retained. Its NASM
objects contain build-directory variance, so x86_64 byte reproducibility and
runtime support are not accepted or required by this task. Integrity checks on
retained artifacts do not reverse that scope decision.

```sh
source scripts/macos_env.sh
python3 scripts/build_vnc_jpeg.py arm64-v8a --native-sdk "$OHOS_SDK_HOME/native" --verify-signature
python3 scripts/update_vnc_jpeg_compliance.py
python3 scripts/verify_vnc_jpeg.py
```

Production archives use the retained API23 SDK to preserve the compatible
baseline; the App is linked with the actual API26 SDK. The production CMake
gate verifies archive/header hashes before linking and hides the static
library symbols. Hvigor never downloads source or runs dependency installers.
Host tests build the same source archive independently; sanitizer tests disable
ASM and instrument the C dependency too. Host and OHOS build profiles are not
interchangeable evidence.

The wrapper creates/destroys one fresh TurboJPEG C instance per image, disables
ICC/marker retention, enforces exact rectangle dimensions, 8-bit supported
components, pixels/stride/input bounds, a progressive scan ceiling and an
intermediate-buffer memory limit. These bounds do not prove a total RSS or
hard preemption deadline. C-library longjmp stays inside the TurboJPEG C API.
No PNG/file-loading API is used. A failure invalidates the current Tight/FBU
without presenting partially decoded pixels.

`verify_vnc_jpeg.py` checks source/signing hashes, original headers/notices,
generator/source identities, complete output inventory, every ar object's ELF
architecture, SPDX packages/files/relationships/verification code, artifact
hashes and packaged notices. It is invoked by Light and Release compliance.
Actual HarmonyOS runtime, device latency/RSS/cancellation, server matrix and
the full VNC plan's release gates remain separate acceptance steps.
