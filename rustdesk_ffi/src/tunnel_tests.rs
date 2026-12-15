// tunnel_tests.rs — the SSH-over-RustDesk byte pump (T-1) against a fake
// controlled device: login, the switch to raw, then plain bytes both ways.
//
// What the controlled side *receives* is asserted as often as what the local
// end gets: after the switch to raw the pump must never inject a byte of its
// own, and the bytes the application writes must arrive unchanged.

use crate::channel::auth::Secret;
use crate::channel::error::ChannelErrorCode;
use crate::channel::registry::ChannelRegistry;
use crate::channel::tunnel::{self, TunnelEnd, TunnelHandle, PUMP_CHUNK, SOCKET_BUFFER_BYTES};
use crate::channel::{
    establish_with, ChannelCredentials, ChannelOptions, ChannelPurpose, ChannelRequest, ChannelRoute,
    ChannelSecurity, DialedPeer, NoEvents, PeerPin, RendezvousRoute,
};
use crate::channel_ffi::ChannelHandle;
use crate::channel_test_support::*;
use crate::connector::{RustDeskConnectionStrategy, RustDeskConnector};
use crate::peer_stream::PeerStream;
use crate::protocol::rendezvous_proto::ConnType;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::os::unix::net::UnixStream;
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

const PEER_ID: &str = "722334455";
const BANNER: &[u8] = b"SSH-2.0-OpenSSH_9.6p1 Pump\r\n";

fn request(id: u64) -> ChannelRequest {
    ChannelRequest {
        connection_id: id,
        purpose: ChannelPurpose::PortForward { host: "127.0.0.1".to_string(), port: 22 },
        security: ChannelSecurity::AllowUnverified,
        route: ChannelRoute::Rendezvous(RendezvousRoute {
            host: "127.0.0.1".to_string(),
            port: 21116,
            relay_fallback_port: 21117,
            relay_override_host: None,
            server_key: Secret::new(""),
            api_token: Secret::new(""),
            peer_id: PEER_ID.to_string(),
            shared_access_key: false,
            strategy: RustDeskConnectionStrategy::ForceRelay,
        }),
        credentials: ChannelCredentials { password: Secret::new("pump-pass"), request_approval: false },
        options: ChannelOptions::default(),
        pin: PeerPin::NotApplicable,
        timeouts: crate::channel::login::LoginTimeouts::default(),
    }
}

fn dialer(
    address: SocketAddr,
    signed_pk: Vec<u8>,
    server_key_b64: String,
) -> impl FnMut(&mut RustDeskConnector, &ChannelRequest, ConnType) -> std::io::Result<DialedPeer> {
    move |connector, _request, _conn_type| {
        let stream = TcpStream::connect(address)?;
        let mut peer_stream = PeerStream::from(stream);
        connector.set_connect_state(crate::connector::ConnState::KeyExchanging);
        let verified =
            connector.secure_peer_verified(&mut peer_stream, PEER_ID, &signed_pk, Some(&server_key_b64))?;
        Ok(DialedPeer { stream: peer_stream, verified, login_username: PEER_ID.to_string() })
    }
}

/// Log in on the device side and put the first raw bytes in the same write as
/// the LoginResponse. Returns the device's raw stream for the test body.
fn device_login(mut io: PeerIo, identity: &ed25519_dalek::SigningKey, first_raw: &[u8]) -> TcpStream {
    io.key_exchange(PEER_ID, identity).expect("key exchange");
    io.send(&hash_message("salt", "challenge"));
    let _login = io.recv_login();
    io.send_batch_then_raw(&[login_ok_message("Linux", "1.5.1", false)], first_raw);
    let stream = io.stream;
    stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    stream
}

struct Tunnel {
    handle: TunnelHandle,
    local: UnixStream,
    registry: Arc<ChannelRegistry>,
}

fn open<F>(registry: &Arc<ChannelRegistry>, id: u64, first_raw: &'static [u8], serve: F) -> (Tunnel, thread::JoinHandle<()>)
where
    F: FnOnce(TcpStream) + Send + 'static,
{
    let server_key = new_signing_key();
    let identity = new_signing_key();
    let signed = server_signed_pk(&server_key, PEER_ID, &identity);
    let (address, peer) = spawn_peer({
        let identity = identity.clone();
        move |io| serve(device_login(io, &identity, first_raw))
    });
    let mut dial = dialer(address, signed, public_key_base64(&server_key));
    let channel = establish_with(registry, request(id), &NoEvents, &mut dial).expect("login");
    let (handle, local) = tunnel::start(channel).expect("pump");
    (Tunnel { handle, local, registry: Arc::clone(registry) }, thread::spawn(move || {
        peer.join().unwrap();
    }))
}

fn read_exact_within(stream: &mut impl Read, count: usize, wait: Duration) -> Vec<u8> {
    let mut out = Vec::with_capacity(count);
    let deadline = Instant::now() + wait;
    let mut buffer = vec![0u8; 8192];
    while out.len() < count {
        assert!(Instant::now() < deadline, "timed out after {} of {count} bytes", out.len());
        match stream.read(&mut buffer[..(count - out.len()).min(8192)]) {
            Ok(0) => panic!("stream closed after {} of {count} bytes", out.len()),
            Ok(n) => out.extend_from_slice(&buffer[..n]),
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
            Err(e) => panic!("read failed: {e}"),
        }
    }
    out
}

fn wait_until(what: &str, wait: Duration, mut condition: impl FnMut() -> bool) {
    let deadline = Instant::now() + wait;
    while !condition() {
        assert!(Instant::now() < deadline, "timed out waiting for: {what}");
        thread::sleep(Duration::from_millis(10));
    }
}

fn registry() -> Arc<ChannelRegistry> {
    ChannelRegistry::new(4, 8)
}

#[test]
fn the_residual_banner_reaches_the_local_end_first_and_both_directions_carry_plain_bytes() {
    let registry = registry();
    let (silent_tx, silent_rx) = std::sync::mpsc::channel::<()>();
    let (mut tunnel, device) = open(&registry, 720_001, BANNER, move |mut stream| {
        // The pump must not have written a byte of its own.
        let mut one = [0u8; 1];
        stream.set_read_timeout(Some(Duration::from_millis(250))).unwrap();
        match stream.read(&mut one) {
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
            other => panic!("the pump wrote to the device before the application did: {other:?}"),
        }
        silent_tx.send(()).unwrap();
        stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut request = [0u8; 12];
        stream.read_exact(&mut request).unwrap();
        assert_eq!(&request, b"client-hello");
        stream.write_all(b"server-reply").unwrap();
        // Keep the stream until the application closes.
        let mut rest = Vec::new();
        let _ = stream.read_to_end(&mut rest);
        assert!(rest.is_empty(), "nothing else may arrive: {} bytes", rest.len());
    });
    tunnel.local.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
    // The banner that shared a segment with the LoginResponse comes first, whole.
    let banner = read_exact_within(&mut tunnel.local, BANNER.len(), Duration::from_secs(3));
    assert_eq!(banner, BANNER);
    silent_rx.recv_timeout(Duration::from_secs(3)).expect("the device saw silence first");
    tunnel.local.write_all(b"client-hello").unwrap();
    let reply = read_exact_within(&mut tunnel.local, 12, Duration::from_secs(3));
    assert_eq!(reply, b"server-reply");
    assert_eq!(tunnel.registry.len(), 1, "the place is held for as long as the tunnel lives");
    tunnel.handle.close();
    device.join().unwrap();
    let (to_peer, from_peer) = tunnel.handle.totals();
    assert_eq!(to_peer, 12);
    assert_eq!(from_peer, (BANNER.len() + 12) as u64);
    assert_eq!(tunnel.registry.len(), 0, "closing gives the place back");
}

#[test]
fn a_device_that_drops_the_target_ends_the_local_end_at_once_and_frees_the_place() {
    // Q06: a dead target must show as EOF now, not after SSH keepalives.
    let registry = registry();
    let (mut tunnel, device) = open(&registry, 720_002, b"", |stream| {
        thread::sleep(Duration::from_millis(150));
        drop(stream);
    });
    tunnel.local.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
    let started = Instant::now();
    let mut buffer = [0u8; 16];
    let read = tunnel.local.read(&mut buffer).expect("an orderly end, not an error");
    assert_eq!(read, 0, "end of stream");
    assert!(started.elapsed() < Duration::from_secs(2), "took {:?}", started.elapsed());
    device.join().unwrap();
    wait_until("pump threads gone", Duration::from_secs(3), || tunnel.handle.finished());
    assert_eq!(tunnel.handle.end_reason(), TunnelEnd::PeerEnded);
    assert_eq!(tunnel.registry.len(), 0);
}

#[test]
fn the_application_closing_its_end_shuts_the_device_connection_down_at_once() {
    let registry = registry();
    let (tunnel, device) = open(&registry, 720_003, b"", |mut stream| {
        let mut rest = Vec::new();
        let started = Instant::now();
        // EOF (or a reset) arrives promptly after the local close.
        let _ = stream.read_to_end(&mut rest);
        assert!(started.elapsed() < Duration::from_secs(3), "slow shutdown: {:?}", started.elapsed());
    });
    let Tunnel { handle, local, registry: registry_ref } = tunnel;
    drop(local);
    device.join().unwrap();
    wait_until("pump threads gone", Duration::from_secs(3), || handle.finished());
    assert_eq!(handle.end_reason(), TunnelEnd::LocalEnded);
    assert_eq!(registry_ref.len(), 0);
}

#[test]
fn closing_the_handle_ends_both_sides_joins_the_threads_and_is_repeatable() {
    let registry = registry();
    let (mut tunnel, device) = open(&registry, 720_004, b"", |mut stream| {
        let mut rest = Vec::new();
        let _ = stream.read_to_end(&mut rest);
    });
    tunnel.handle.close();
    assert!(tunnel.handle.finished());
    assert_eq!(tunnel.handle.end_reason(), TunnelEnd::Closed);
    tunnel.handle.close();
    tunnel.local.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
    let mut buffer = [0u8; 8];
    assert_eq!(tunnel.local.read(&mut buffer).unwrap_or(0), 0, "the local end sees the close as EOF");
    device.join().unwrap();
    assert_eq!(tunnel.registry.len(), 0);
}

#[test]
fn a_few_megabytes_in_both_directions_arrive_complete_and_in_order() {
    const TOTAL: usize = 3 * 1024 * 1024 + 123;
    fn pattern(salt: u8, len: usize) -> Vec<u8> {
        (0..len).map(|i| ((i * 31 + i / 251) as u8) ^ salt).collect()
    }
    let registry = registry();
    let (tunnel, device) = open(&registry, 720_005, b"", |stream| {
        let mut reader = stream.try_clone().unwrap();
        let mut writer = stream;
        let echo = thread::spawn(move || {
            let received = read_exact_within(&mut reader, TOTAL, Duration::from_secs(30));
            assert_eq!(received, pattern(0x5a, TOTAL), "client to device");
        });
        writer.write_all(&pattern(0xa5, TOTAL)).unwrap();
        echo.join().unwrap();
    });
    let Tunnel { mut handle, local, registry: registry_ref } = tunnel;
    let mut reader = local.try_clone().unwrap();
    let mut writer = local;
    let producer = thread::spawn(move || writer.write_all(&pattern(0x5a, TOTAL)).unwrap());
    let received = read_exact_within(&mut reader, TOTAL, Duration::from_secs(30));
    assert_eq!(received, pattern(0xa5, TOTAL), "device to client");
    producer.join().unwrap();
    device.join().unwrap();
    handle.close();
    assert_eq!(registry_ref.len(), 0);
}

#[test]
fn a_device_that_stops_reading_applies_back_pressure_instead_of_buffering_without_bound() {
    let registry = registry();
    let (mut tunnel, device) = open(&registry, 720_006, b"", |mut stream| {
        // Never reads; wait for the application side to give up.
        let mut rest = Vec::new();
        stream.set_read_timeout(Some(Duration::from_secs(20))).unwrap();
        thread::sleep(Duration::from_millis(1500));
        let _ = stream.read_to_end(&mut rest);
    });
    tunnel.local.set_nonblocking(true).unwrap();
    let chunk = vec![7u8; PUMP_CHUNK];
    let mut written = 0usize;
    let mut stalled_for = 0;
    let started = Instant::now();
    // 128 MiB is far more than loopback socket buffers can absorb.
    while written < 128 * 1024 * 1024 && started.elapsed() < Duration::from_secs(10) {
        match tunnel.local.write(&chunk) {
            Ok(n) => {
                written += n;
                stalled_for = 0;
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                stalled_for += 1;
                if stalled_for > 30 {
                    break;
                }
                thread::sleep(Duration::from_millis(20));
            }
            Err(e) => panic!("{e}"),
        }
    }
    assert!(written < 128 * 1024 * 1024, "the pump kept accepting {written} bytes");
    tunnel.handle.close();
    device.join().unwrap();
}

#[test]
fn the_place_is_held_until_the_tunnel_ends_so_the_connection_limit_counts_live_tunnels() {
    let registry = ChannelRegistry::new(1, 2);
    let (mut first, device) = open(&registry, 720_007, b"", |mut stream| {
        let mut rest = Vec::new();
        let _ = stream.read_to_end(&mut rest);
    });
    // The same device again is refused while the first tunnel lives.
    let server_key = new_signing_key();
    let identity = new_signing_key();
    let mut unused = dialer("127.0.0.1:9".parse().unwrap(), server_signed_pk(&server_key, PEER_ID, &identity), public_key_base64(&server_key));
    let refused = establish_with(&registry, request(720_008), &NoEvents, &mut unused).err().expect("limit");
    assert_eq!(refused.code, ChannelErrorCode::TooManyConnections);
    first.handle.close();
    device.join().unwrap();
    assert_eq!(registry.len(), 0);
}

#[test]
fn buffering_is_bounded_by_design() {
    // One chunk per direction in user space; both socketpair ends are capped.
    assert_eq!(PUMP_CHUNK, 32 * 1024);
    assert_eq!(SOCKET_BUFFER_BYTES, 64 * 1024);
    assert!(PUMP_CHUNK as i32 + 4 * SOCKET_BUFFER_BYTES < 512 * 1024);
}

#[test]
fn a_terminal_channel_never_reaches_the_pump() {
    // The type of the hand-off already refuses; this pins the pump to ports.
    let source = include_str!("channel/tunnel.rs");
    assert!(source.contains("into_port_forward_raw"));
    assert!(!source.contains("into_terminal"));
}
