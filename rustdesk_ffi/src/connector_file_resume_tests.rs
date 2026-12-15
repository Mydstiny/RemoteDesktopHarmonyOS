// RDK-03: cross-session resume over a local protocol peer. Each scenario breaks a transfer at 50 %, opens a new
// connection (a new session) and checks the continued file byte for byte, or checks that a contradicting peer
// sends the transfer back to the whole file without splicing.
mod file_resume_wire {
    use super::*;
    use crate::file_resume::{FileResumeContext, ResumeStore, RESUME_BLOCK};
    use crate::file_transfer::{DownloadSink, TransferRegistry, UploadSource};
    use crate::protocol::message_proto::{
        FileAction, FileAction_oneof_union, FileDirectory, FileEntry, FileResponse, FileResponse_oneof_union,
        FileTransferBlock, FileTransferDigest, FileTransferDone, FileTransferSendConfirmRequest, FileType, Misc,
    };
    use rand::{RngCore, SeedableRng};
    use sha2::{Digest, Sha256};
    use std::fs::{File, FileTimes, OpenOptions};
    use std::io::ErrorKind;
    use std::os::unix::fs::FileExt;
    use std::time::UNIX_EPOCH;

    const MODIFIED: u64 = 1_700_000_321;
    const BLOCKS: usize = 16;
    const SIZE: usize = BLOCKS * RESUME_BLOCK as usize - 4321;
    const HALF: u64 = (BLOCKS / 2) as u64;

    fn source_bytes(seed: u64) -> Vec<u8> {
        let mut data = vec![0u8; SIZE];
        rand::rngs::StdRng::seed_from_u64(seed).fill_bytes(&mut data);
        // Make the first half compressible so both block encodings cross the resume boundary.
        for (i, byte) in data[..SIZE / 3].iter_mut().enumerate() {
            *byte = (i % 7) as u8;
        }
        data
    }

    fn temp_file(tag: &str) -> File {
        let path = std::env::temp_dir().join(format!(
            "rd-resume-wire-{tag}-{}-{}",
            std::process::id(),
            crate::safe_diagnostics::sensitive_id(&format!("{:?}", Instant::now()))
        ));
        let file = OpenOptions::new().read(true).write(true).create_new(true).open(&path).unwrap();
        std::fs::remove_file(path).unwrap();
        file
    }

    fn store(tag: &str) -> ResumeStore {
        ResumeStore::at(std::env::temp_dir().join(format!(
            "rd-resume-wire-store-{tag}-{}-{}",
            std::process::id(),
            crate::safe_diagnostics::sensitive_id(&format!("{:?}", Instant::now()))
        )))
    }

    fn resumable_connector(address: std::net::SocketAddr, store: &ResumeStore) -> RustDeskConnector {
        let mut connector = plain_file_connector(address);
        connector.set_file_resume(Some(FileResumeContext { store: store.clone(), route: "id|rs.test|21116|42".into() }));
        connector
    }

    fn send(socket: &mut TcpStream, message: &Message) -> std::io::Result<()> {
        wire::write_frame(socket, &message.write_to_bytes().unwrap())
    }

    fn response(union: FileResponse_oneof_union) -> Message {
        let mut response = FileResponse::new();
        response.union = Some(union);
        let mut message = Message::new();
        message.union = Some(Message_oneof_union::file_response(response));
        message
    }

    fn block(index: u64, bytes: &[u8], compress: bool) -> Message {
        let mut block = FileTransferBlock::new();
        block.set_id(1);
        block.set_blk_id(index as u32);
        if compress {
            block.set_data(zstd::bulk::compress(bytes, 1).unwrap());
            block.set_compressed(true);
        } else {
            block.set_data(bytes.to_vec());
        }
        response(FileResponse_oneof_union::block(block))
    }

    #[derive(Clone, Copy, PartialEq, Debug)]
    enum Serve {
        /// Sends blocks 0..HALF and closes the connection.
        BreakAtHalf,
        /// Honours the confirmed offset and sends the rest with its block index.
        Honour,
        /// Ignores the offset and starts again at block 0.
        Restart,
        /// Claims a block index the offset does not name.
        WrongIndex,
        /// Sends a 96 KiB block at the offset (another block size).
        WideBlocks,
    }

    /// A download peer for `data`; returns the offset it was asked to start from.
    fn download_peer(listener: TcpListener, data: Vec<u8>, serve: Serve) -> thread::JoinHandle<u64> {
        thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            socket.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            wire::read_frame(&mut socket).unwrap(); // send request
            let mut directory = FileDirectory::new();
            directory.set_id(1);
            directory.set_path("/srv/big.bin".into());
            let mut entry = FileEntry::new();
            entry.set_entry_type(FileType::File);
            entry.set_size(data.len() as u64);
            entry.set_modified_time(MODIFIED);
            directory.mut_entries().push(entry);
            send(&mut socket, &response(FileResponse_oneof_union::dir(directory))).unwrap();
            let mut digest = FileTransferDigest::new();
            digest.set_id(1);
            digest.set_file_size(data.len() as u64);
            digest.set_last_modified(MODIFIED);
            send(&mut socket, &response(FileResponse_oneof_union::digest(digest))).unwrap();
            let offset = match file_action_of(&mut socket) {
                FileAction_oneof_union::send_confirm(confirm) => u64::from(confirm.get_offset_blk()),
                other => panic!("confirmation required, got {other:?}"),
            };
            let chunk = RESUME_BLOCK as usize;
            match serve {
                Serve::BreakAtHalf => {
                    assert_eq!(offset, 0);
                    for index in 0..HALF {
                        let start = index as usize * chunk;
                        send(&mut socket, &block(index, &data[start..start + chunk], index % 2 == 0)).unwrap();
                    }
                    let _ = socket.shutdown(Shutdown::Both);
                    return offset;
                }
                Serve::WrongIndex => {
                    let start = offset as usize * chunk;
                    let _ = send(&mut socket, &block(offset + 1, &data[start..start + chunk], false));
                }
                Serve::WideBlocks => {
                    let start = offset as usize * chunk;
                    let _ = send(&mut socket, &block(offset, &data[start..start + chunk + chunk / 2], false));
                }
                Serve::Honour | Serve::Restart => {
                    let first = if serve == Serve::Restart { 0 } else { offset };
                    for (n, piece) in data[first as usize * chunk..].chunks(chunk).enumerate() {
                        // The restarting peer behaves like an old one: no block index at all.
                        let index = if serve == Serve::Restart { 0 } else { first + n as u64 };
                        send(&mut socket, &block(index, piece, n % 3 == 0)).unwrap();
                    }
                    let mut done = FileTransferDone::new();
                    done.set_id(1);
                    send(&mut socket, &response(FileResponse_oneof_union::done(done))).unwrap();
                }
            }
            // Wait for the client to hang up.
            while wire::read_frame(&mut socket).is_ok() {}
            offset
        })
    }

    fn download(store: &ResumeStore, data: &[u8], serve: Serve) -> (std::io::Result<()>, File, u64) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let peer = download_peer(listener, data.to_vec(), serve);
        let mut connector = resumable_connector(address, store);
        let stage = temp_file("stage");
        let sink = DownloadSink::new(stage.try_clone().unwrap(), data.len() as u64, MODIFIED).unwrap();
        let job = TransferRegistry::default().insert(1, data.len() as u64).unwrap();
        let result = connector.download_file_stream("/srv/big.bin", sink, &job);
        drop(connector);
        (result, stage, peer.join().unwrap())
    }

    fn contents(file: &File) -> Vec<u8> {
        let mut bytes = vec![0; file.metadata().unwrap().len() as usize];
        file.read_exact_at(&mut bytes, 0).unwrap();
        bytes
    }

    #[test]
    fn download_broken_at_half_resumes_in_a_new_session_and_matches_the_source() {
        let store = store("dl-half");
        let data = source_bytes(11);
        let (first, stage, offset) = download(&store, &data, Serve::BreakAtHalf);
        assert!(first.is_err());
        assert_eq!(offset, 0);
        assert_eq!(stage.metadata().unwrap().len(), HALF * RESUME_BLOCK);

        let (second, stage, offset) = download(&store, &data, Serve::Honour);
        second.unwrap();
        assert_eq!(offset, HALF, "the new session continues after the verified half");
        let received = contents(&stage);
        assert_eq!(Sha256::digest(&received), Sha256::digest(&data));
        // A finished download leaves nothing to resume.
        let (_, _, offset) = download(&store, &data, Serve::Honour);
        assert_eq!(offset, 0);
    }

    #[test]
    fn download_peer_that_starts_over_completes_as_a_whole_file() {
        let store = store("dl-restart");
        let data = source_bytes(12);
        assert!(download(&store, &data, Serve::BreakAtHalf).0.is_err());
        let (result, stage, offset) = download(&store, &data, Serve::Restart);
        result.unwrap();
        assert_eq!(offset, HALF);
        assert_eq!(Sha256::digest(contents(&stage)), Sha256::digest(&data));
    }

    #[test]
    fn download_contradicting_block_index_or_size_fails_and_next_attempt_is_whole() {
        for serve in [Serve::WrongIndex, Serve::WideBlocks] {
            let store = store("dl-contradict");
            let data = source_bytes(13);
            assert!(download(&store, &data, Serve::BreakAtHalf).0.is_err());
            let (result, stage, offset) = download(&store, &data, serve);
            assert_eq!(offset, HALF);
            let error = result.unwrap_err();
            assert_eq!(error.kind(), ErrorKind::InvalidData, "{serve:?}");
            assert_eq!(error.to_string(), "resume block identity mismatch");
            // Nothing after the restored prefix was written.
            assert_eq!(stage.metadata().unwrap().len(), HALF * RESUME_BLOCK, "{serve:?}");
            let (result, stage, offset) = download(&store, &data, Serve::Honour);
            result.unwrap();
            assert_eq!(offset, 0, "{serve:?}: the record is gone, so the file is transferred whole");
            assert_eq!(Sha256::digest(contents(&stage)), Sha256::digest(&data));
        }
    }

    #[test]
    fn download_of_a_changed_remote_file_never_reuses_the_old_prefix() {
        let store = store("dl-changed");
        let data = source_bytes(14);
        assert!(download(&store, &data, Serve::BreakAtHalf).0.is_err());
        // Same path and peer, other content and size: the prefix of the old file must not be spliced in.
        let mut changed = source_bytes(15);
        changed.truncate(SIZE - 1);
        let (result, stage, offset) = download(&store, &changed, Serve::Honour);
        result.unwrap();
        assert_eq!(offset, 0);
        assert_eq!(Sha256::digest(contents(&stage)), Sha256::digest(&changed));
    }

    // ---------------------------------------------------------------- upload

    fn upload_source(data: &[u8]) -> UploadSource {
        let file = temp_file("upload");
        file.write_all_at(data, 0).unwrap();
        file.set_times(FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(MODIFIED))).unwrap();
        UploadSource::file(file).unwrap()
    }

    #[derive(Clone, Copy, PartialEq, Debug)]
    enum Receive {
        /// Confirms a new file, keeps blocks 0..HALF and closes the session.
        BreakAtHalf,
        /// Confirms the offset named by the sender's resume digest (as a confirmation).
        ConfirmOffset(u64),
        /// Reports its partial copy with a digest; the sender confirms the offset.
        OfferPartial(u64),
    }

    struct Received {
        is_resume: bool,
        transferred: u64,
        first_block: Option<u64>,
        bytes: Vec<u8>,
    }

    fn upload_peer(listener: TcpListener, receive: Receive) -> thread::JoinHandle<Received> {
        thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            socket.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            wire::read_frame(&mut socket).unwrap(); // receive request
            let offer: Message = protobuf::parse_from_bytes(&wire::read_frame(&mut socket).unwrap()).unwrap();
            let digest = offer.get_file_response().get_digest().clone();
            assert_eq!((digest.get_file_size(), digest.get_last_modified()), (SIZE as u64, MODIFIED));
            let mut received = Received {
                is_resume: digest.get_is_resume(),
                transferred: digest.get_transferred_size(),
                first_block: None,
                bytes: Vec::new(),
            };
            match receive {
                Receive::BreakAtHalf | Receive::ConfirmOffset(_) => {
                    let mut confirm = FileTransferSendConfirmRequest::new();
                    confirm.set_id(1);
                    confirm.set_offset_blk(match receive { Receive::ConfirmOffset(n) => n as u32, _ => 0 });
                    let mut action = FileAction::new();
                    action.union = Some(FileAction_oneof_union::send_confirm(confirm));
                    let mut message = Message::new();
                    message.union = Some(Message_oneof_union::file_action(action));
                    send(&mut socket, &message).unwrap();
                }
                Receive::OfferPartial(blocks) => {
                    let mut digest = FileTransferDigest::new();
                    digest.set_id(1);
                    digest.set_is_upload(true);
                    digest.set_is_resume(true);
                    digest.set_file_size(SIZE as u64);
                    digest.set_last_modified(MODIFIED);
                    digest.set_transferred_size(blocks * RESUME_BLOCK);
                    send(&mut socket, &response(FileResponse_oneof_union::digest(digest))).unwrap();
                    match file_action_of(&mut socket) {
                        FileAction_oneof_union::send_confirm(confirm) => {
                            assert_eq!(u64::from(confirm.get_offset_blk()), blocks);
                        }
                        other => panic!("confirmation required, got {other:?}"),
                    }
                }
            }
            let mut closed = false;
            loop {
                let Ok(frame) = wire::read_frame(&mut socket) else { break };
                let message: Message = protobuf::parse_from_bytes(&frame).unwrap();
                match message.get_file_response().union.as_ref() {
                    Some(FileResponse_oneof_union::block(b)) if !closed => {
                        received.first_block.get_or_insert(u64::from(b.get_blk_id()));
                        let raw = if b.get_compressed() {
                            zstd::bulk::decompress(b.get_data(), 65536).unwrap()
                        } else {
                            b.get_data().to_vec()
                        };
                        received.bytes.extend_from_slice(&raw);
                        if receive == Receive::BreakAtHalf && received.bytes.len() as u64 == HALF * RESUME_BLOCK {
                            // The receiver's session ends here: what it holds is exactly the first half.
                            let mut misc = Misc::new();
                            misc.set_close_reason("network lost".into());
                            let mut message = Message::new();
                            message.union = Some(Message_oneof_union::misc(misc));
                            let _ = send(&mut socket, &message);
                            closed = true;
                        }
                    }
                    Some(FileResponse_oneof_union::done(_)) if !closed => {
                        let mut done = FileTransferDone::new();
                        done.set_id(1);
                        let _ = send(&mut socket, &response(FileResponse_oneof_union::done(done)));
                    }
                    _ => {}
                }
            }
            received
        })
    }

    fn upload(store: &ResumeStore, data: &[u8], receive: Receive, overwrite: bool) -> (std::io::Result<()>, Received) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let peer = upload_peer(listener, receive);
        let mut connector = resumable_connector(address, store);
        let job = TransferRegistry::default().insert(1, SIZE as u64).unwrap();
        let result = connector.upload_file_stream("/home/qa/big.bin", upload_source(data), &job, overwrite);
        drop(connector);
        (result, peer.join().unwrap())
    }

    #[test]
    fn upload_broken_at_half_resumes_in_a_new_session_and_the_receiver_reassembles_the_source() {
        for confirm_by_digest in [false, true] {
            let store = store("ul-half");
            let data = source_bytes(21);
            let (first, held) = upload(&store, &data, Receive::BreakAtHalf, false);
            assert_eq!(first.unwrap_err().kind(), ErrorKind::ConnectionAborted);
            assert!(!held.is_resume);
            assert_eq!(held.bytes.len() as u64, HALF * RESUME_BLOCK);

            let receive = if confirm_by_digest { Receive::OfferPartial(HALF) } else { Receive::ConfirmOffset(HALF) };
            let (second, rest) = upload(&store, &data, receive, false);
            second.unwrap();
            assert!(rest.is_resume, "the new session announces the earlier attempt");
            assert!(rest.transferred >= HALF * RESUME_BLOCK);
            assert_eq!(rest.first_block, Some(HALF), "blocks continue at the confirmed index");
            let mut whole = held.bytes[..(HALF * RESUME_BLOCK) as usize].to_vec();
            whole.extend_from_slice(&rest.bytes);
            assert_eq!(Sha256::digest(&whole), Sha256::digest(&data));
            // Finished: the next upload of the same file announces no resume.
            let (third, again) = upload(&store, &data, Receive::ConfirmOffset(0), false);
            third.unwrap();
            assert!(!again.is_resume);
            assert_eq!(Sha256::digest(&again.bytes), Sha256::digest(&data));
        }
    }

    #[test]
    fn upload_offset_beyond_what_was_sent_fails_and_the_next_attempt_is_whole() {
        let store = store("ul-beyond");
        let data = source_bytes(22);
        assert!(upload(&store, &data, Receive::BreakAtHalf, false).0.is_err());
        let (result, rest) = upload(&store, &data, Receive::ConfirmOffset(BLOCKS as u64 - 1), false);
        assert_eq!(result.unwrap_err().to_string(), "unverified resume offset");
        assert!(rest.bytes.is_empty(), "no block may follow an unverified offset");
        let (result, whole) = upload(&store, &data, Receive::ConfirmOffset(0), false);
        result.unwrap();
        assert!(!whole.is_resume);
        assert_eq!(Sha256::digest(&whole.bytes), Sha256::digest(&data));
    }

    #[test]
    fn upload_of_a_changed_source_does_not_announce_or_accept_a_resume() {
        let store = store("ul-changed");
        let data = source_bytes(23);
        assert!(upload(&store, &data, Receive::BreakAtHalf, false).0.is_err());
        // The local file was edited since (other bytes, newer time): the record no longer matches it.
        let mut changed = data.clone();
        changed[0] ^= 0xff;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let peer = thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            socket.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            wire::read_frame(&mut socket).unwrap();
            let offer: Message = protobuf::parse_from_bytes(&wire::read_frame(&mut socket).unwrap()).unwrap();
            let digest = offer.get_file_response().get_digest().clone();
            let mut confirm = FileTransferSendConfirmRequest::new();
            confirm.set_id(1);
            confirm.set_offset_blk(HALF as u32);
            let mut action = FileAction::new();
            action.union = Some(FileAction_oneof_union::send_confirm(confirm));
            let mut message = Message::new();
            message.union = Some(Message_oneof_union::file_action(action));
            send(&mut socket, &message).unwrap();
            let blocks = std::iter::from_fn(|| wire::read_frame(&mut socket).ok()).count();
            (digest.get_is_resume(), blocks)
        });
        let file = temp_file("changed");
        file.write_all_at(&changed, 0).unwrap();
        file.set_times(FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(MODIFIED + 60))).unwrap();
        let mut connector = resumable_connector(address, &store);
        let job = TransferRegistry::default().insert(1, SIZE as u64).unwrap();
        let error = connector
            .upload_file_stream("/home/qa/big.bin", UploadSource::file(file).unwrap(), &job, false)
            .unwrap_err();
        drop(connector);
        let (is_resume, frames) = peer.join().unwrap();
        assert!(!is_resume);
        assert_eq!(frames, 0);
        assert_eq!(error.to_string(), "unverified resume offset");
    }
}
