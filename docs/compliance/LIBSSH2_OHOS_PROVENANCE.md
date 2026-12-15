# libssh2 ARM64 provenance

The ARM64 SSH/SFTP library uses the libssh2 1.11.1 release archive retained at
`libs/libssh2/source/libssh2-1.11.1.tar.gz`. Its SHA-256 is
`d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7`.
The original BSD-3-Clause license is in that archive and
`libs/libssh2/install/share/doc/libssh2/COPYING`. The installed public headers
match the release. [Upstream release](https://github.com/libssh2/libssh2/releases/tag/libssh2-1.11.1).

The patch in `scripts/patches/libssh2/` pairs the OpenSSL DER signature
allocation with OpenSSL cleanup on all exits and uses bounded storage for
temporary EC public-key encoding. Returned SSH signatures and key buffers
remain owned by the libssh2 session allocator.
[Upstream signing allocator fix](https://github.com/libssh2/libssh2/commit/3186a1a7ce972cf6f457ee45d0e1351c3c88d74c).

`scripts/build_libssh2.py` verifies the source SHA-256 before extraction and
builds a static PIC archive with the existing ARM64 OpenSSL inputs and SSH
compression enabled against the target SDK's system zlib (`zlib@openssh.com`,
offered only when a host turns compression on; SSH-09). zlib is linked from the
device system and not redistributed; the `zlib.h` hash is recorded with the other
inputs. The DevEco native SDK used for the rebuild is API 26 version 26.0.0.105.
Two isolated rebuilds produced the same archive SHA-256
`e347fd421d9c61764df6e0f0df030ab52d3753a203ced83e1e96f13badf4f8aa`. The archive
keeps its 28 AArch64 members and the same 141 public `libssh2_` symbols as the
previous compression-disabled archive
(`812ea8c260bc351dee349e3b4f28d2549a9992b9450080bdb99fae0b8ee509e7`). Input and output hashes are recorded in
`libs/libssh2/install/arm64-v8a/BUILD_METADATA.json` and
`THIRD_PARTY_ARTIFACTS.sha256`. The retained x86_64 archives are historical
inputs under decision D-030.

```sh
source scripts/macos_env.sh
python3 scripts/build_libssh2.py /tmp/libssh2-ohos-arm64 --ohos-native "$DEVECO_SDK_HOME/default/openharmony/native"
cmp /tmp/libssh2-ohos-arm64/lib/libssh2.a libs/libssh2/install/arm64-v8a/lib/libssh2.a
```

A clean checkout rebuilt the tracked archive byte for byte with native SDK 26.0.0.105. The standalone API 23 toolchain selected by the general macOS environment produces a different archive.

The ARM64 macOS build uses the same patch and host OpenSSL. The loopback
OpenSSH tests pass under AddressSanitizer with both ECDSA and RSA client
identities. HarmonyOS runtime and device interoperability are separate
acceptance steps.

## OpenSSH PAM interoperability

Use a disposable ARM64 Linux guest with OpenSSH and an ordinary PAM password
stack that issues one non-echoing prompt. Create guest test accounts
`rdqaone`, `rdqatwo`, `rdqamfa` and `rdqafinal`. Save only the generated test
passwords for the first three in `rdqaone.p`, `rdqatwo.p` and `rdqamfa.p` in
the temporary host fixture directory.

Generate one authorized P-256 key and one rejected P-256 key on the host.
Copy the guest helper and the authorized public key to the disposable guest.

```sh
ssh-keygen -q -t ecdsa -b 256 -m PEM -N '' -f "$fixture/client"
ssh-keygen -q -t ecdsa -b 256 -m PEM -N '' -f "$fixture/rejected-client"
scp scripts/tests/ssh_jump_pam_guest.py "$fixture/client.pub" "${guest}:./"
```

Run `sudo python3 ssh_jump_pam_guest.py client.pub | tee guest.json` in the
guest. All four sshd listeners bind to its loopback interface. Copy
`guest.json` to the host fixture directory and forward only the `one` listener
port from that manifest. A separate terminal can keep the forward open while
the host test runs.

```sh
scp "${guest}:./guest.json" "$fixture/guest.json"
guest_port=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["listeners"]["one"]["port"])' "$fixture/guest.json")
ssh -NT -o ExitOnForwardFailure=yes -L "127.0.0.1:$host_port:127.0.0.1:$guest_port" "$guest"

python3 scripts/tests/test_ssh_file_fallback_sshd.py \
    --libssh2-prefix "$host_libssh2" --sanitize address \
    --pam-fixture "$fixture" --pam-first-port "$host_port"
```

The host test checks 1, 2 and 3 pinned PAM hops, the ECDSA-to-PAM transition
and rejection of an unauthorized key without a PAM prompt. It verifies
terminal commands, target SFTP bytes and allocation cleanup. Stop the guest
helper and the forward after the matrix. The guest helper reports the
OpenSSH first-hop partial and rejected-key counts at shutdown.
