use super::*;
use crate::protocol::{
    message_proto::{Message, Message_oneof_union},
    wire,
};
use protobuf::Message as ProtoMessage;
use std::net::TcpListener;
use std::os::fd::AsRawFd;
use std::sync::mpsc;
use std::time::Duration;

#[derive(Clone, Copy)]
enum StreamOutcome {
    PeerClosed,
    LoginRejected,
    TcpReset,
}

type Report = (i32, String);

extern "C" fn on_stream_ended(state: FfiConnectionState, message: *const c_char, user_data: *mut c_void) {
    // The fixture keeps this sender alive until rustdesk_disconnect joins the worker.
    let sender = unsafe { &*user_data.cast::<mpsc::Sender<Report>>() };
    let message = unsafe { CStr::from_ptr(message) }.to_string_lossy().into_owned();
    let _ = sender.send((state as i32, message));
}

const PEER_DETAIL: &str = "fixture private text mentions timeout and password";

fn run_direct_stream(outcome: StreamOutcome, connection_id: u64) -> Report {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let (release_peer, hold_peer) = mpsc::channel();
    let peer = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        stream.set_read_timeout(Some(Duration::from_secs(4))).unwrap();
        let mut challenge = Message::new();
        challenge.mut_hash().set_salt("fixture-salt".to_owned());
        challenge.mut_hash().set_challenge("fixture-challenge".to_owned());
        wire::write_frame(&mut stream, &challenge.write_to_bytes().unwrap()).unwrap();
        let request: Message = protobuf::parse_from_bytes(&wire::read_frame(&mut stream).unwrap()).unwrap();
        assert!(request.has_login_request());
        let mut login = Message::new();
        let info = login.mut_login_response().mut_peer_info();
        info.set_platform("Linux".to_owned());
        info.set_version("1.4.7".to_owned());
        wire::write_frame(&mut stream, &login.write_to_bytes().unwrap()).unwrap();

        let mut probe = Message::new();
        probe.mut_test_delay().set_time(25);
        wire::write_frame(&mut stream, &probe.write_to_bytes().unwrap()).unwrap();
        loop {
            let frame: Message = protobuf::parse_from_bytes(&wire::read_frame(&mut stream).unwrap()).unwrap();
            if let Some(Message_oneof_union::test_delay(echo)) = frame.union {
                assert_eq!(echo.get_time(), 25);
                break;
            }
        }

        let mut terminal = Message::new();
        match outcome {
            StreamOutcome::PeerClosed => terminal.mut_misc().set_close_reason(PEER_DETAIL.to_owned()),
            StreamOutcome::LoginRejected => terminal.mut_login_response().set_error(PEER_DETAIL.to_owned()),
            StreamOutcome::TcpReset => {
                let linger = libc::linger { l_onoff: 1, l_linger: 0 };
                let rc = unsafe {
                    libc::setsockopt(
                        stream.as_raw_fd(),
                        libc::SOL_SOCKET,
                        libc::SO_LINGER,
                        (&linger as *const libc::linger).cast(),
                        std::mem::size_of::<libc::linger>() as libc::socklen_t,
                    )
                };
                assert_eq!(rc, 0);
                return;
            }
        }
        wire::write_frame(&mut stream, &terminal.write_to_bytes().unwrap()).unwrap();
        // An explicit end must be reported while the socket is still open.
        assert!(hold_peer.recv_timeout(Duration::from_secs(4)).is_ok());
    });

    let host = CString::new("127.0.0.1").unwrap();
    let password = CString::new("fixture-password").unwrap();
    let empty = CString::default();
    let config = RustDeskConfig {
        host: host.as_ptr(),
        port: i32::from(port),
        key: empty.as_ptr(),
        username: empty.as_ptr(),
        password: password.as_ptr(),
        width: 0,
        height: 0,
        codec: 0,
        image_quality: 1,
        privacy_mode: false,
        audio_enabled: false,
        profile: RustDeskProfile::Balanced,
        fps: 0,
        direct_connection: true,
        auth_mode: 0,
        key_mode: 0,
        token: empty.as_ptr(),
        connection_id,
        relay_fallback_port: 21117,
    };
    let (sender, reports) = mpsc::channel::<Report>();
    let sender = Box::new(sender);
    let opaque = (&*sender as *const mpsc::Sender<Report>).cast_mut().cast();
    let handle = rustdesk_connect(&config, None, None, None, Some(on_stream_ended), opaque);
    assert!(!handle.is_null());
    let report = reports.recv_timeout(Duration::from_secs(2));
    let _ = release_peer.send(());
    rustdesk_disconnect(handle);
    peer.join().unwrap();
    report.unwrap()
}

#[test]
fn actual_direct_callback_reports_close_and_login_rejection_without_peer_text() {
    for (outcome, id, code, detail) in [
        (
            StreamOutcome::PeerClosed,
            0x7109_1011,
            "peer_session_ended",
            "the remote device ended the session",
        ),
        (
            StreamOutcome::LoginRejected,
            0x7109_1012,
            "stream_login_rejected",
            "the remote device rejected this session login",
        ),
    ] {
        assert_eq!(
            run_direct_stream(outcome, id),
            (
                FfiConnectionState::Error as i32,
                format!("RDERR|stage=stream|code={code}|attempt={id}|detail={detail}"),
            ),
        );
    }
}

#[test]
fn actual_direct_callback_keeps_the_tcp_reset_reason() {
    let (state, message) = run_direct_stream(StreamOutcome::TcpReset, 0x7109_1013);
    assert_eq!(state, FfiConnectionState::Error as i32);
    assert!(message.starts_with("streaming failed: "), "{message}");
    assert!(message.to_ascii_lowercase().contains("reset"), "{message}");
}
