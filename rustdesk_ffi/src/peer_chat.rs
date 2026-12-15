//! Text chat with the controlled peer (`Misc::chat_message`), both directions.
//!
//! Outgoing text goes through the reliable control queue like any other Misc.
//! Incoming text waits in a small bounded inbox that the app drains by polling
//! (`rustdesk_take_chat_message`); when nobody drains it the oldest message is
//! dropped, so a chatty peer can never grow memory.

use crate::protocol::message_proto::{ChatMessage, Message, Message_oneof_union, Misc};
use std::collections::VecDeque;
use std::sync::Mutex;

/// Longest chat text accepted in either direction, in UTF-8 bytes.
pub(crate) const CHAT_TEXT_MAX_BYTES: usize = 4096;
/// Incoming messages kept for the app at most.
pub(crate) const CHAT_INBOX_CAPACITY: usize = 32;

pub(crate) fn chat_message(text: &str) -> Message {
    let mut chat = ChatMessage::new();
    chat.set_text(text.to_string());
    let mut misc = Misc::new();
    misc.set_chat_message(chat);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::misc(misc));
    message
}

/// Outgoing text the app may send: non-empty after trimming and within the byte limit.
pub(crate) fn valid_outgoing_text(text: &str) -> bool {
    !text.trim().is_empty() && text.len() <= CHAT_TEXT_MAX_BYTES
}

/// Cut `text` to at most `CHAT_TEXT_MAX_BYTES`, on a character boundary.
fn bounded(text: &str) -> String {
    if text.len() <= CHAT_TEXT_MAX_BYTES {
        return text.to_string();
    }
    let mut end = CHAT_TEXT_MAX_BYTES;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text[..end].to_string()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ChatTake {
    Empty,
    /// The next message needs this many bytes; it stays queued.
    TooSmall(usize),
    Taken(usize),
}

#[derive(Default)]
struct ChatInboxState {
    messages: VecDeque<String>,
    dropped: u64,
}

#[derive(Default)]
pub(crate) struct ChatInbox {
    state: Mutex<ChatInboxState>,
}

impl ChatInbox {
    /// Queue text the peer sent. Empty text is ignored; text over the limit is cut.
    pub(crate) fn push(&self, text: &str) {
        if text.is_empty() {
            return;
        }
        let Ok(mut state) = self.state.lock() else { return; };
        if state.messages.len() >= CHAT_INBOX_CAPACITY {
            state.messages.pop_front();
            state.dropped += 1;
            eprintln!("[RustDesk-FFI] chat inbox full, dropped oldest total={}", state.dropped);
        }
        state.messages.push_back(bounded(text));
    }

    /// Copy the oldest message into `buffer` and remove it, or report the size it needs.
    pub(crate) fn take_into(&self, buffer: &mut [u8]) -> ChatTake {
        let Ok(mut state) = self.state.lock() else { return ChatTake::Empty; };
        let Some(front) = state.messages.front() else { return ChatTake::Empty; };
        let length = front.len();
        if buffer.len() < length {
            return ChatTake::TooSmall(length);
        }
        buffer[..length].copy_from_slice(front.as_bytes());
        state.messages.pop_front();
        ChatTake::Taken(length)
    }

    pub(crate) fn clear(&self) {
        if let Ok(mut state) = self.state.lock() {
            state.messages.clear();
        }
    }

    #[cfg(test)]
    pub(crate) fn len(&self) -> usize {
        self.state.lock().map(|state| state.messages.len()).unwrap_or(0)
    }

    #[cfg(test)]
    pub(crate) fn dropped(&self) -> u64 {
        self.state.lock().map(|state| state.dropped).unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::message_proto::Misc_oneof_union;

    #[test]
    fn chat_message_is_a_misc_chat() {
        let message = chat_message("你好 peer");
        let Some(Message_oneof_union::misc(misc)) = message.union else { panic!("not misc") };
        let Some(Misc_oneof_union::chat_message(chat)) = misc.union else { panic!("not chat") };
        assert_eq!(chat.get_text(), "你好 peer");
    }

    #[test]
    fn outgoing_text_must_be_non_blank_and_bounded() {
        assert!(valid_outgoing_text("hi"));
        assert!(!valid_outgoing_text(""));
        assert!(!valid_outgoing_text(" \n\t"));
        assert!(valid_outgoing_text(&"a".repeat(CHAT_TEXT_MAX_BYTES)));
        assert!(!valid_outgoing_text(&"a".repeat(CHAT_TEXT_MAX_BYTES + 1)));
    }

    #[test]
    fn inbox_is_fifo_and_keeps_a_message_the_buffer_cannot_hold() {
        let inbox = ChatInbox::default();
        let mut buffer = [0u8; 16];
        assert_eq!(inbox.take_into(&mut buffer), ChatTake::Empty);
        inbox.push("first");
        inbox.push("");
        inbox.push("second message!!");
        let mut small = [0u8; 3];
        assert_eq!(inbox.take_into(&mut small), ChatTake::TooSmall(5));
        assert_eq!(inbox.take_into(&mut buffer), ChatTake::Taken(5));
        assert_eq!(&buffer[..5], b"first");
        assert_eq!(inbox.take_into(&mut buffer), ChatTake::Taken(16));
        assert_eq!(&buffer[..16], b"second message!!");
        assert_eq!(inbox.take_into(&mut buffer), ChatTake::Empty);
    }

    #[test]
    fn inbox_drops_the_oldest_beyond_capacity_and_cuts_long_text_on_a_char_boundary() {
        let inbox = ChatInbox::default();
        for index in 0..CHAT_INBOX_CAPACITY + 3 {
            inbox.push(&format!("m{}", index));
        }
        assert_eq!(inbox.len(), CHAT_INBOX_CAPACITY);
        assert_eq!(inbox.dropped(), 3);
        let mut buffer = vec![0u8; CHAT_TEXT_MAX_BYTES];
        assert_eq!(inbox.take_into(&mut buffer), ChatTake::Taken(2));
        assert_eq!(&buffer[..2], b"m3");
        inbox.clear();

        // 3-byte characters: 4096 is not a multiple of 3, so the cut lands on 4095.
        inbox.push(&"字".repeat(2000));
        let ChatTake::Taken(length) = inbox.take_into(&mut buffer) else { panic!("not taken") };
        assert_eq!(length, 4095);
        assert!(std::str::from_utf8(&buffer[..length]).is_ok());
    }
}
