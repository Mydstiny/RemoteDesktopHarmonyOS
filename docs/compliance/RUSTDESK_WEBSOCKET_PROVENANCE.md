# RustDesk WS/WSS transport provenance

The transport adapts binary WebSocket messages to the existing RustDesk
BytesCodec framing at the shared PeerStream boundary. There is no second
login, encryption, clipboard or file-transfer implementation. The ID server,
relay ticket renewal, presence/Key probe and peer/file session use this same
boundary. A WS ID route requests relay instead of attempting raw TCP NAT
classification through a reverse proxy.

## Sources and locked dependencies

- RustDesk framing reference: upstream hbb_common `src/websocket.rs`,
  https://github.com/rustdesk/hbb_common/blob/master/src/websocket.rs .
  Binary messages carry the protocol payload without the TCP BytesCodec
  header. This adapter is locally authored and does not vendor that source.
- tokio-tungstenite: exact 0.30.0, handshake/connect and
  `rustls-tls-webpki-roots`; default features disabled.
- Rustls: Cargo.lock resolves 0.23.46, ring/std/tls12;
  default features disabled. futures-util supplies the asynchronous sink.
- Cargo.lock is the authority for the complete graph. The 28 newly locked
  registry archives were downloaded and verified against their Cargo SHA-256
  checksums. The independent inventory and full upstream notices are
  RUSTDESK_WEBSOCKET_DEPENDENCIES.lock.json and
  RUSTDESK_WEBSOCKET_LICENSE_NOTICES.txt. SPDX records were regenerated with
  scripts/generate_sbom.ps1, preserving managed asset/vendor records.
- Upstream implementation and license sources:
  https://github.com/snapview/tokio-tungstenite/tree/v0.30.0 ,
  https://github.com/snapview/tungstenite-rs ,
  https://github.com/rustls/rustls .

## Runtime and trust boundary

Full ws:// and wss:// URLs preserve explicit port, IPv6 and case-sensitive
reverse-proxy paths. Embedded credentials, query credentials, fragments,
invalid authorities and HTTP/API URLs are rejected. URL ports/defaults
(80/443) take precedence over TCP form defaults. ID and Relay URLs are
independent; the API URL is never guessed as a transport.

WSS uses Rustls certificate-chain and hostname validation with the bundled
WebPKI roots, including certificate validity checks. There is no insecure
verifier, redirect following, WSS-to-WS downgrade or global trust change.
User-installed private CAs, self-signed certificates, HTTP Basic proxy
credentials and nonstandard private panel protocols have no client trust or
credential-import UI in this increment. The UI explains the corresponding
certificate/proxy failure and administrator action; these are not certified
as supported environments.

Each stream owns one bounded worker with independently polled read/write futures: 16 outbound chunks of 32 KiB, 32 MiB
inbound queue, 16 MiB message/frame limit, connection deadline, cancellation
checks, clone-compatible read/write timeouts and ping keepalive. TLS/WS
errors use fixed sanitized messages. Traffic scope 3 counts binary payloads,
including RustDesk encryption, excluding WS/TLS/network overhead.

## Evidence and limitations

Host tests use a real local WebSocket socket, protocol protobufs and TLS
fixtures. The TLS test generates a temporary CA/leaf/key using openssl,
checks trusted chain, untrusted chain and hostname mismatch, then removes
the fixture. No private key is committed. A test-only injected root does not
expose or enable custom trust in the application.

Host checks, OHOS compilation/linking and HAP evidence are recorded in the
compatibility plan and CURRENT.md. Loopback tests are not actual hbbs/hbbr,
provider, peer desktop, device, screen, audio or file-integrity acceptance.
Those matrix entries remain OPEN until exercised against their real topology.
