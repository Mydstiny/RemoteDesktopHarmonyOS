//! Host tests for the RDK-01 transport rollout, the RDK-02 peer interaction
//! entries and the RDK-06 per-display touch pan, at the C ABI level.

use crate::control_inbox::{PERMISSION_BLOCK_INPUT, PERMISSION_RESTART};
use crate::tests::test_client_with_display_state;
use crate::*;
use std::ffi::c_void;

fn handle(client: &mut RustDeskClient) -> *mut c_void {
    (client as *mut RustDeskClient).cast::<c_void>()
}

// ---------------------------------------------------------------- RDK-01

#[test]
fn default_rollout_publishes_only_the_base_release() {
    let caps = transport_capabilities_v1_for(0);
    assert_eq!(caps, release_transport_capabilities_v1());
    assert_eq!(caps.connection_strategy_mask & RUSTDESK_CONNECTION_STRATEGY_AUTO, 0);
    assert_eq!(caps.peer_candidate_transport_mask, RUSTDESK_PEER_CANDIDATE_TRANSPORT_TCP);
    assert_eq!(caps.nat_traversal_flags, 0);
    assert_eq!(caps.rollout_supported_mask, RUSTDESK_TRANSPORT_ROLLOUT_SUPPORTED);
    assert_eq!(caps.rollout_enabled_mask, 0);
    assert_eq!(
        validate_connection_strategy_for_rollout(connector::RustDeskConnectionStrategy::Auto, 0)
            .unwrap_err()
            .kind(),
        std::io::ErrorKind::Unsupported
    );
    for strategy in [
        connector::RustDeskConnectionStrategy::ForceRelay,
        connector::RustDeskConnectionStrategy::DirectIp,
    ] {
        assert!(validate_connection_strategy_for_rollout(strategy, 0).is_ok());
    }
}

#[test]
fn each_rollout_bit_publishes_its_own_capability() {
    let auto = transport_capabilities_v1_for(RUSTDESK_TRANSPORT_ROLLOUT_AUTO_TCP_FIRST);
    assert_ne!(auto.connection_strategy_mask & RUSTDESK_CONNECTION_STRATEGY_AUTO, 0);
    assert_eq!(auto.peer_candidate_transport_mask, RUSTDESK_PEER_CANDIDATE_TRANSPORT_TCP);
    assert_eq!(auto.nat_traversal_flags, 0);
    assert!(validate_connection_strategy_for_rollout(
        connector::RustDeskConnectionStrategy::Auto,
        RUSTDESK_TRANSPORT_ROLLOUT_AUTO_TCP_FIRST
    )
    .is_ok());

    let udp = RUSTDESK_TRANSPORT_ROLLOUT_AUTO_TCP_FIRST | RUSTDESK_TRANSPORT_ROLLOUT_UDP_KCP;
    let udp_caps = transport_capabilities_v1_for(udp);
    assert_eq!(
        udp_caps.peer_candidate_transport_mask,
        RUSTDESK_PEER_CANDIDATE_TRANSPORT_TCP | RUSTDESK_PEER_CANDIDATE_TRANSPORT_UDP_KCP
    );
    assert_eq!(udp_caps.nat_traversal_flags, connector::RUSTDESK_NAT_FLAG_UDP_MAPPING);

    let all = transport_capabilities_v1_for(RUSTDESK_TRANSPORT_ROLLOUT_SUPPORTED);
    assert_eq!(
        all.nat_traversal_flags,
        connector::RUSTDESK_NAT_FLAG_UDP_MAPPING | connector::RUSTDESK_NAT_FLAG_IPV6_CANDIDATE
    );
    assert_eq!(all.rollout_enabled_mask, RUSTDESK_TRANSPORT_ROLLOUT_SUPPORTED);
}

#[test]
fn rollout_bits_need_the_bit_they_build_on() {
    assert!(transport_rollout_valid(0));
    assert!(transport_rollout_valid(RUSTDESK_TRANSPORT_ROLLOUT_SUPPORTED));
    assert!(!transport_rollout_valid(RUSTDESK_TRANSPORT_ROLLOUT_UDP_KCP));
    assert!(!transport_rollout_valid(
        RUSTDESK_TRANSPORT_ROLLOUT_AUTO_TCP_FIRST | RUSTDESK_TRANSPORT_ROLLOUT_NAT_IPV6
    ));
    assert!(!transport_rollout_valid(1 << 3));
    // An invalid rollout publishes nothing beyond the base release.
    assert_eq!(transport_capabilities_v1_for(RUSTDESK_TRANSPORT_ROLLOUT_UDP_KCP), release_transport_capabilities_v1());
    // The setter refuses it and leaves the current rollout alone.
    let before = current_transport_rollout();
    assert!(!rustdesk_set_transport_rollout_v1(RUSTDESK_TRANSPORT_ROLLOUT_NAT_IPV6));
    assert!(!rustdesk_set_transport_rollout_v1(0x80));
    assert_eq!(current_transport_rollout(), before);
}

#[test]
fn nat_flags_are_released_only_under_auto_and_only_for_published_bits() {
    use connector::RustDeskConnectionStrategy::{Auto, ForceRelay};
    let udp = RUSTDESK_TRANSPORT_ROLLOUT_AUTO_TCP_FIRST | RUSTDESK_TRANSPORT_ROLLOUT_UDP_KCP;
    assert!(nat_flags_released(ForceRelay, 0, 0));
    assert!(!nat_flags_released(Auto, connector::RUSTDESK_NAT_FLAG_UDP_MAPPING, 0));
    assert!(!nat_flags_released(ForceRelay, connector::RUSTDESK_NAT_FLAG_UDP_MAPPING, udp));
    assert!(nat_flags_released(Auto, connector::RUSTDESK_NAT_FLAG_UDP_MAPPING, udp));
    assert!(!nat_flags_released(Auto, connector::RUSTDESK_NAT_FLAG_IPV6_CANDIDATE, udp));
    assert!(nat_flags_released(
        Auto,
        connector::RUSTDESK_NAT_FLAG_UDP_MAPPING | connector::RUSTDESK_NAT_FLAG_IPV6_CANDIDATE,
        RUSTDESK_TRANSPORT_ROLLOUT_SUPPORTED
    ));
}

#[test]
fn capability_record_layout_is_32_bytes() {
    assert_eq!(std::mem::size_of::<RustDeskTransportCapabilitiesV1>(), 32);
    assert_eq!(std::mem::align_of::<RustDeskTransportCapabilitiesV1>(), 4);
    assert_eq!(std::mem::offset_of!(RustDeskTransportCapabilitiesV1, connection_strategy_mask), 8);
    assert_eq!(std::mem::offset_of!(RustDeskTransportCapabilitiesV1, rollout_supported_mask), 20);
    assert_eq!(std::mem::offset_of!(RustDeskTransportCapabilitiesV1, reserved), 28);
}

// ---------------------------------------------------------------- RDK-02

#[test]
fn chat_entries_validate_text_and_drain_the_inbox() {
    let mut client = test_client_with_display_state(RustDeskDisplayState::default());
    let ptr = handle(&mut client);
    let text = "hello 你好";
    assert!(rustdesk_send_chat_message(ptr, text.as_ptr(), text.len()));
    assert!(matches!(
        client.controls.take_batch(8).as_slice(),
        [ControlMsg::ChatMessage { text }] if text == "hello 你好"
    ));
    assert!(!rustdesk_send_chat_message(ptr, "   ".as_ptr(), 3));
    assert!(!rustdesk_send_chat_message(ptr, [0xffu8, 0xfe].as_ptr(), 2));
    assert!(!rustdesk_send_chat_message(std::ptr::null_mut(), text.as_ptr(), text.len()));
    let long = "a".repeat(peer_chat::CHAT_TEXT_MAX_BYTES + 1);
    assert!(!rustdesk_send_chat_message(ptr, long.as_ptr(), long.len()));

    let mut out_len = usize::MAX;
    let mut buffer = [0u8; 8];
    assert_eq!(rustdesk_take_chat_message(ptr, buffer.as_mut_ptr(), buffer.len(), &mut out_len), 0);
    assert_eq!(out_len, 0);
    client.controls.chat.push("peer says hi");
    assert_eq!(rustdesk_take_chat_message(ptr, buffer.as_mut_ptr(), buffer.len(), &mut out_len), -1);
    assert_eq!(out_len, 12);
    let mut big = [0u8; 32];
    assert_eq!(rustdesk_take_chat_message(ptr, big.as_mut_ptr(), big.len(), &mut out_len), 1);
    assert_eq!(&big[..out_len], b"peer says hi");
    assert_eq!(rustdesk_take_chat_message(ptr, std::ptr::null_mut(), 4, &mut out_len), -2);
    assert_eq!(rustdesk_take_chat_message(ptr, big.as_mut_ptr(), big.len(), std::ptr::null_mut()), -2);
}

#[test]
fn answering_a_peer_voice_call_through_the_c_abi() {
    let mut client = test_client_with_display_state(RustDeskDisplayState::default());
    let ptr = handle(&mut client);
    assert_eq!(rustdesk_get_incoming_voice_call(std::ptr::null_mut()), -1);
    assert_eq!(rustdesk_get_incoming_voice_call(ptr), 0);
    assert!(!rustdesk_answer_voice_call(ptr, true, 0), "nothing to answer");

    client.controls.voice.on_peer_request(true, 1_234, std::time::Instant::now());
    assert_eq!(rustdesk_get_incoming_voice_call(ptr), 1_234);
    assert!(!rustdesk_answer_voice_call(ptr, true, 999), "wrong timestamp");
    assert!(rustdesk_answer_voice_call(ptr, true, 1_234));
    assert_eq!(rustdesk_get_voice_call_state(ptr), voice_call::VOICE_CALL_ACTIVE);
    assert!(matches!(
        client.controls.take_batch(8).as_slice(),
        [ControlMsg::VoiceCallResponse { accepted: true, req_timestamp: 1_234 }]
    ));

    // Refusing sends accepted=false and leaves no call running.
    let mut other = test_client_with_display_state(RustDeskDisplayState::default());
    let other_ptr = handle(&mut other);
    other.controls.voice.on_peer_request(true, 55, std::time::Instant::now());
    assert!(rustdesk_answer_voice_call(other_ptr, false, 0));
    assert_eq!(rustdesk_get_voice_call_state(other_ptr), voice_call::VOICE_CALL_IDLE);
    assert!(matches!(
        other.controls.take_batch(8).as_slice(),
        [ControlMsg::VoiceCallResponse { accepted: false, req_timestamp: 55 }]
    ));

    // A closed session cannot queue the answer: an accepted call falls back to FAILED.
    let mut closing = test_client_with_display_state(RustDeskDisplayState::default());
    let closing_ptr = handle(&mut closing);
    closing.controls.voice.on_peer_request(true, 66, std::time::Instant::now());
    closing.controls.request_shutdown();
    assert!(!rustdesk_answer_voice_call(closing_ptr, true, 0));
}

#[test]
fn restart_and_block_input_need_an_explicitly_granted_permission() {
    let mut client = test_client_with_display_state(RustDeskDisplayState::default());
    let ptr = handle(&mut client);
    assert!(!rustdesk_send_restart_remote(std::ptr::null_mut()));
    // Unknown permission: refused (fail closed), unlike ordinary input.
    assert!(!rustdesk_send_restart_remote(ptr));
    assert!(!rustdesk_send_toggle_block_input(ptr, true));
    assert!(client.controls.take_batch(8).is_empty());

    client.controls.update_permission(PERMISSION_RESTART, false);
    client.controls.update_permission(PERMISSION_BLOCK_INPUT, false);
    assert!(!rustdesk_send_restart_remote(ptr));
    assert!(!rustdesk_send_toggle_block_input(ptr, true));

    client.controls.update_permission(PERMISSION_RESTART, true);
    client.controls.update_permission(PERMISSION_BLOCK_INPUT, true);
    assert!(rustdesk_send_restart_remote(ptr));
    assert!(rustdesk_send_toggle_block_input(ptr, true));
    assert!(rustdesk_send_toggle_block_input(ptr, false));
    assert!(matches!(
        client.controls.take_batch(8).as_slice(),
        [
            ControlMsg::RestartRemote,
            ControlMsg::ToggleBlockInput { on: true },
            ControlMsg::ToggleBlockInput { on: false }
        ]
    ));

    // A revoked permission also drops what is still queued.
    assert!(rustdesk_send_toggle_block_input(ptr, true));
    client.controls.update_permission(PERMISSION_BLOCK_INPUT, false);
    assert!(client.controls.take_batch(8).is_empty());
}

#[test]
fn restart_and_block_input_wire_encoding() {
    use crate::protocol::message_proto::{Misc_oneof_union, OptionMessage_BoolOption};
    let restart = connector::RustDeskConnector::build_restart_remote_message();
    assert!(matches!(restart.get_misc().union, Some(Misc_oneof_union::restart_remote_device(true))));
    let block = connector::RustDeskConnector::build_block_input_message(true);
    assert_eq!(block.get_misc().get_option().get_block_input(), OptionMessage_BoolOption::Yes);
    let unblock = connector::RustDeskConnector::build_block_input_message(false);
    assert_eq!(unblock.get_misc().get_option().get_block_input(), OptionMessage_BoolOption::No);
}

// ---------------------------------------------------------------- RDK-06

fn two_displays() -> RustDeskDisplayState {
    let mut state = RustDeskDisplayState::default();
    state.current_display = 0;
    state.displays = vec![
        RustDeskDisplayInfoState { display: 0, x: 0, y: 0, width: 1920, height: 1080, online: true, ..Default::default() },
        RustDeskDisplayInfoState { display: 1, x: 1920, y: -200, width: 2560, height: 1440, online: true, ..Default::default() },
    ];
    state
}

#[test]
fn touch_pan_for_display_moves_positions_by_the_display_origin_and_keeps_deltas() {
    let mut client = test_client_with_display_state(two_displays());
    let ptr = handle(&mut client);
    assert!(rustdesk_send_touch_pan_for_display(ptr, 0, 10, 20, 1));
    assert!(rustdesk_send_touch_pan_for_display(ptr, 1, -3, 4, 1));
    assert!(rustdesk_send_touch_pan_for_display(ptr, 2, 15, 25, 1));
    assert!(matches!(
        client.controls.take_batch(8).as_slice(),
        [
            ControlMsg::TouchPanStart { x: 1930, y: -180 },
            ControlMsg::TouchPanUpdate { x: -3, y: 4 },
            ControlMsg::TouchPanEnd { x: 1935, y: -175 }
        ]
    ));
    // display < 0 follows the current display (0 at the origin); invalid phases and handles are refused.
    assert!(rustdesk_send_touch_pan_for_display(ptr, 0, 10, 20, -1));
    assert!(matches!(client.controls.take_batch(8).as_slice(), [ControlMsg::TouchPanStart { x: 10, y: 20 }]));
    assert!(!rustdesk_send_touch_pan_for_display(ptr, 3, 0, 0, 1));
    assert!(!rustdesk_send_touch_pan_for_display(std::ptr::null_mut(), 0, 0, 0, 1));
}

#[test]
fn touch_pan_positions_saturate_instead_of_wrapping() {
    assert!(matches!(
        touch_pan_message_for_display(0, i32::MAX, i32::MIN, (10, -10)),
        Some(ControlMsg::TouchPanStart { x: i32::MAX, y: i32::MIN })
    ));
    assert!(touch_pan_message_for_display(-1, 0, 0, (0, 0)).is_none());
}
