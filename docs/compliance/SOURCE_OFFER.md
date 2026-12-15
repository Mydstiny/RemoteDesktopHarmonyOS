# Corresponding source offer

每个 HAP release 页面必须提供与产物完全一致的 source tag、源码归档、
SPDX SBOM、release manifest、RustDesk proto 修订/哈希和第三方来源。
Tight/JPEG 对应源码包含 `libs/jpeg-turbo-source/` 下未修改的 libjpeg-turbo
3.2.1 官方签名归档、公钥与签名、`VNC_JPEG_DEPENDENCIES.lock.json`、
`VNC_JPEG_PROVENANCE.md`、`scripts/build_vnc_jpeg.py`、每 ABI manifest 与完整许可。
归档已包含其固定 libspng/zlib 源码及测试 ICC 的原始单独声明；无需网络即可取得。
NASM 仅为重建 x86_64 的宿主工具，其版本/源码 URL/hash 也在 lock 中，不链接进 HAP。
源码长期地址为 `https://github.com/Mydstiny/RemoteDesktopHarmonyOS`。

ARM64 SSH/SFTP 对应 libssh2 1.11.1 上游发行归档、
`scripts/patches/libssh2/` 下的 OpenSSL ECDSA 补丁和
`scripts/build_libssh2.py`。源码路径、原始 BSD-3-Clause 许可、构建清单和
精确产物哈希见 `LIBSSH2_OHOS_PROVENANCE.md`。

FFmpeg 8.1.2 的本次 ARM64 静态库对应官方 commit
`38b88335f99e76ed89ff3c93f877fdefce736c13`，归档 URL、独立于原 release
归档的 SHA-256、源码树和许可哈希见 `FFMPEG_OHOS_PROVENANCE.md`。
分发对应包时必须同时提供该精确源码归档、`scripts/prepare_ffmpeg_source.py`、
`scripts/build_ffmpeg_softdec_ohos.sh`、ARM64 `BUILD_METADATA.json`、完整 LGPL
许可及接收者重新链接所需的应用对象/构建材料；正式发布门继续核验这些交付物。
现有 x86_64 库仍对应原 release 归档，不把 ARM64 新增的 H.264/HEVC
配置追认给旧 x86_64 产物。独立 Debug 格式探针通过不替代发布源码交付。

FreeRDP/WinPR 对应源码由公开子模块基线
`5a10d7b6b79a2fbc62e8eba77085cd356dc303a6` 与
`patches/freerdp-ohos/` 下十八个有序补丁共同构成。源码归档必须同时包含
子模块 gitlink、补丁系列和
`docs/compliance/FREERDP_OHOS_PROVENANCE.md`；应用后 tree 必须是
`35b8832f69e7a3d7a24ffcc8520a178bc9b9985c`。

Moonlight 产物一旦进入 HAP，源码归档必须完整包含
`entry/src/main/cpp/moonlight/upstream/moonlight-common-c/`、项目的
`vendor-build/` 与 `patches/`，并保持以下版本不变：moonlight-common-c
`e41355ea01670fd4c830b384009d31dd0339a705`、ENet
`aca87840b57f045a1f7f9299e4b1b9b8e2a5e2f1`、nanors
`b1e3c22ca0cdc0bb83e3cd6ed1a2fc77869ed99a`。归档中的
`UPSTREAM.lock.json`、SPDX 文件记录和
`THIRD_PARTY_ARTIFACTS.sha256` 必须通过
`scripts/verify_moonlight_vendor.py`，因此构建者不依赖网络也能取得并
核验本 HAP 对应的完整上游源码。若任何 project patch 存在，源码归档
必须同时包含补丁、基准 revision、应用顺序和修改说明。

ARM64 发布包的 `librdpnapi.so` 和 `libremotedesk_moonlight_secondary.so`
来自同一固定上游。对应源码还包括项目的
`entry/src/main/cpp/moonlight/media/MoonlightCommonCoreApi.*`、
`moonlight_secondary.exports` 和应用 CMake 构建定义。

发布包中的 Moonlight 协议图标源码是
`entry/src/main/resources/base/media/icon_moonlight.svg`。源码归档必须同时
包含 `docs/compliance/MOONLIGHT_ICON_PROVENANCE.md`，使接收者能够核对
Moonlight Qt 固定 revision `2e13ed9977bc31c73caf8428f08f58d793313ece`、
GPL-3.0-only 许可、原始 SVG 哈希
`6fd0ee4fe5b4aad5abaa5d5c9acb9f7d1bda0abadfe9d1582115de9b4ba16aa2`、
确定性单色转换和本地文件哈希
`4f5ef547e33767287e3438a6d1598a1bdef6e49df4678a5f7f214ec58c9e5886`。

签名证书、口令、AGConnect secret 与用户数据不是对应源码的一部分；
非秘密配置结构和构建说明必须包含在源码归档中。
