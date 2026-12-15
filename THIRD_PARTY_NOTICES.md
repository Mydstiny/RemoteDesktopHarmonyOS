# Third-party notices

RemoteDeskHarmonyOS is an AGPL-3.0-or-later combined work. The following
components remain under their upstream licenses; consult the referenced
source and license files before redistribution.

| Component | Source / locked version | License | Local role |
|---|---|---|---|
| libjpeg-turbo | Signed 3.2.1 release archive, revision `7b4993786d856cbccabfc0ed2f923ba000e326cc`; `docs/compliance/VNC_JPEG_DEPENDENCIES.lock.json` | BSD-3-Clause, IJG, Zlib; exact original notices bundled in `rawfile/vnc-jpeg-notices.txt` | Bounded Tight/JPEG decode to BGRA; corresponding signed source shipped offline; see `VNC_JPEG_PROVENANCE.md` |
| libspng and private zlib | 0.7.4 / 1.3.2 within the same pinned libjpeg-turbo source | BSD-2-Clause, libpng-2.0 / Zlib | Static TurboJPEG build inputs; private prefixed zlib symbols remain separate from the OHOS system zlib |
| RustDesk protocol definitions | rustdesk/rustdesk commit `93d064a9b0eb58ab94db88ff727a877ef773c0d8`, hbb_common gitlink `387603f47cbb15c0d3dc3d67ae3396d3eb707daf`; trailing whitespace removed locally | AGPL-3.0 | `rustdesk_vendor/.../protos` code generation |
| FreeRDP / WinPR | `freerdp-ohos-3.33` public-base gitlink `5a10d7b6b79a2fbc62e8eba77085cd356dc303a6` (upstream FreeRDP tag 3.33.0) plus the ordered local patch series in `patches/freerdp-ohos/`; effective tree `35b8832f69e7a3d7a24ffcc8520a178bc9b9985c`; upstream FreeRDP | Apache-2.0 | RDP protocol/static libraries (see provenance) |
| OpenSSL | bundled build inputs/artifacts under `libs/openssl` | Apache-2.0 | TLS and cryptography |
| FFmpeg | 8.1.2 source archives and bundled OHOS artifacts; see `docs/compliance/FFMPEG_OHOS_PROVENANCE.md` | LGPL-2.1-or-later; GPL/non-free components disabled | VP8/VP9/AV1 fallback; ARM64 additionally builds native H.264/HEVC for explicit format probes, with production use gated separately |
| libssh2 | 1.11.1 release source with the ARM64 OpenSSL ECDSA ownership backport in `scripts/patches/libssh2/` | BSD-3-Clause | SSH/SFTP. Original `COPYING` in `libs/libssh2/install/share/doc/libssh2/`. Build inputs and artifact hashes in `docs/compliance/LIBSSH2_OHOS_PROVENANCE.md`. |
| Mbed TLS | bundled artifacts under `libs/mbedtls` | Apache-2.0 | cryptography support |
| Opus | 1.5.2, built by `scripts/build_opus_ohos.sh` | BSD-3-Clause | ARM64 RDP microphone encoding, and RustDesk and Moonlight audio |
| Distortion Waves | 0.1.0, `packages/distortion-waves/src/{renderer,model}.ts` of github.com/Jakubantalik/Libraries.dev, as carried by Liquid Glass UI v3.4 | MIT, Copyright (c) 2026 Jakub Antalik; full notice in `entry/src/main/cpp/render/page_sweep_shaders.h` | 精简设置's 应用 animation: the wave's GLSL verbatim, its timeline ported to C++ (`page_sweep.cpp`) |
| Liquid Glass UI | v3.4, `glass-gather.ts` and the turn of `glass-sweep.ts` of github.com/bilalgursen/liquid-glass | MIT, Copyright (c) 2026 Bilal Abdullah Gürşen; same notice | the page's lean (GLSL, changed where marked RemoteDesk) and the turn's timing |
| Liquid Glass UI | v3.4, `ui/glass/runtime.ts` (FRAGMENT), with the measures and springs of `Switch.tsx`, `Checkbox.tsx`, `RangeSlider.tsx` and `glass-lens.tsx` | MIT, Copyright (c) 2026 Bilal Abdullah Gürşen; full notice in `entry/src/main/cpp/render/glass_control_shaders.h` | glass switch, checkbox, slider and tabs: the GLSL verbatim, drawn and moved by `glass_control.cpp` |
| zlib | platform/API 23 system library; see `docs/compliance/ZLIB_SYSTEM_PROVENANCE.md` | Zlib | VNC ZRLE and FreeRDP compression |
| Rust crates | versions locked in `rustdesk_ffi/Cargo.lock` | per-crate, recorded in SBOM | RustDesk bridge and terminal support |
| RustDesk WS/WSS transport | `tokio-tungstenite` 0.30.0; Rustls 0.23.46; exact transitive archives/checksums in `docs/compliance/RUSTDESK_WEBSOCKET_DEPENDENCIES.lock.json` | MIT; Apache-2.0 OR ISC OR MIT; per-crate expressions and complete notices in `docs/compliance/RUSTDESK_WEBSOCKET_LICENSE_NOTICES.txt` | Binary WebSocket framing and verified TLS; no certificate bypass |
| RustDesk KCP transport | `rustdesk-org/kcp-sys` commit `32a6c09fc6223f54aea83981a6aa8995931d29be`; bundled `skywind3000/kcp` gitlink `7f9805887b0909c52c825925f123e7a84da37167`; see `docs/compliance/RUSTDESK_KCP_PROVENANCE.md` | MIT | Official-compatible RustDesk UDP/KCP peer byte stream; product capability remains release-gated |
| Alacritty terminal | `alacritty_terminal` `0.26.0`; crates.io registry; transitive crates are listed individually in the SBOM | Apache-2.0; per-crate licenses for transitives | Rust VT/ANSI terminal state machine |
| `@hw-agconnect/auth` | `entry/oh-package.json5` / lockfile | Huawei package terms | authentication/cloud integration |
| Hypium / Hamock | root package lock | OpenHarmony package terms | tests only |
<!-- MOONLIGHT_VENDOR_NOTICE_BEGIN -->
| moonlight-common-c | https://github.com/moonlight-stream/moonlight-common-c commit `e41355ea01670fd4c830b384009d31dd0339a705`; tree `405b39fdc543dceb7644bdcda65e1bb4c7a28ab2` | GPL-3.0-only | Moonlight streaming protocol core compiled into the primary app library and the private ARM64 secondary engine; exact original source and license retained under `entry/src/main/cpp/moonlight/upstream/moonlight-common-c` |
| Moonlight ENet fork | https://github.com/cgutman/enet commit `aca87840b57f045a1f7f9299e4b1b9b8e2a5e2f1`; tree `0995d597d91e071eb1e673d93bee797246a00c76` | MIT | common-c pinned reliable UDP transport fork; exact original source and license retained under `entry/src/main/cpp/moonlight/upstream/moonlight-common-c/enet` |
| nanors | https://github.com/sleepybishop/nanors commit `b1e3c22ca0cdc0bb83e3cd6ed1a2fc77869ed99a`; tree `b06686f843269415217ebeb90c8975be297f0d30` | MIT | common-c pinned Reed-Solomon/FEC implementation; exact original source and license retained under `entry/src/main/cpp/moonlight/upstream/moonlight-common-c/nanors` |
<!-- MOONLIGHT_VENDOR_NOTICE_END -->

<!-- MOONLIGHT_ICON_NOTICE_BEGIN -->
| Moonlight Qt official icon | Copyright Moonlight Game Streaming Project contributors; https://github.com/moonlight-stream/moonlight-qt commit `2e13ed9977bc31c73caf8428f08f58d793313ece`; original `app/res/moonlight.svg` SHA-256 `6fd0ee4fe5b4aad5abaa5d5c9acb9f7d1bda0abadfe9d1582115de9b4ba16aa2` | GPL-3.0-only | Deterministic monochrome/tintable transform used only to identify the Moonlight protocol entry; exact geometry, local SHA-256, fallback, attribution and trademark boundary are recorded in `docs/compliance/MOONLIGHT_ICON_PROVENANCE.md` |
<!-- MOONLIGHT_ICON_NOTICE_END -->

<!-- TOTP_BRAND_NOTICE_BEGIN -->
| Simple Icons TOTP brand batch | `simple-icons@16.21.0`; https://github.com/simple-icons/simple-icons/tree/16.21.0 | CC0-1.0 | 251 local community glyphs under `entry/src/main/resources/rawfile/totp-brands/`; per-asset source, revision, SHA-256 and trademark guidance are authoritative in `docs/compliance/totp_brand_manifest.json`; these community glyphs are not asserted to be official logos. 67 exact login domains and 279 reviewed issuer aliases are recorded separately; unproven domains remain empty. |
| TOTP reviewed supplier/logo overrides | Reviewed local assets listed in `officialOverrides` within `totp_brand_manifest.json`; per-asset source, SHA-256 and trademark guidance are authoritative there | 29 reviewed override assets; catalog vectors are labeled separately from official assets; use is limited to supplier identification and remains subject to each brand's trademark rules. |
<!-- TOTP_BRAND_NOTICE_END -->

<!-- SSH_TERMINAL_FONTS_NOTICE_BEGIN -->
| SSH terminal fonts | JetBrains Mono, Fira Code, Source Code Pro, IBM Plex Mono, Cascadia Code, Roboto Mono, Inconsolata, Victor Mono, Fira Mono, Geist Mono, Space Mono, Red Hat Mono, Martian Mono, Anonymous Pro, Commit Mono via `@fontsource/*@5.3.0` (Latin, 400/700 woff2, unmodified); see `docs/compliance/SSH_TERMINAL_FONTS_PROVENANCE.md` | OFL-1.1; per-family copyright notices in `entry/src/main/resources/rawfile/ssh-terminal/fonts/*-LICENSE.txt` | Pro SSH terminal skins in the local xterm WebView |
<!-- SSH_TERMINAL_FONTS_NOTICE_END -->

Artifact hashes are generated in `docs/compliance/THIRD_PARTY_ARTIFACTS.sha256`.
A component with an unknown source, license, or hash is a release blocker.

