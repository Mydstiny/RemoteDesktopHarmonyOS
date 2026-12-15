// Exercises the real transfer methods over a local protocol peer. RUSTDESK_TRANSFER_BENCH_MIB=100
// increases the two payloads for an opt-in comparison against the pre-change sources.
mod wire_progress {
    use super::*;
    use crate::file_transfer::{DownloadSink, TransferRegistry, UploadSource};
    use crate::protocol::message_proto::{
        FileAction, FileAction_oneof_union, FileDirectory, FileEntry, FileResponse,
        FileResponse_oneof_union, FileTransferSendConfirmRequest,
    };
    use rand::{RngCore, SeedableRng};
    use std::io::ErrorKind;
    use sha2::{Digest, Sha256};

    #[test]
    fn download_expires_on_missing_metadata_or_missing_file_progress() {
        for stall_after_metadata in [false, true] {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let (stop, stopped) = std::sync::mpsc::channel();
            let peer = thread::spawn(move || {
                let (mut socket, _) = listener.accept().unwrap();
                wire::read_frame(&mut socket).unwrap();
                if stall_after_metadata {
                    let mut dir = FileDirectory::new();
                    dir.set_id(1);
                    dir.set_path("/qa.bin".to_string());
                    let mut item = FileEntry::new();
                    item.set_name("qa.bin".to_string());
                    item.set_entry_type(FileType::File);
                    item.set_size(1);
                    dir.mut_entries().push(item);
                    let mut response = FileResponse::new();
                    response.union = Some(FileResponse_oneof_union::dir(dir));
                    let mut msg = Message::new();
                    msg.union = Some(Message_oneof_union::file_response(response));
                    wire::write_frame(&mut socket, &msg.write_to_bytes().unwrap()).unwrap();
                }
                // Valid unrelated traffic never extends the selected file's deadline.
                loop {
                    if stopped.recv_timeout(Duration::from_millis(40)).is_ok() { break; }
                    let mut response = FileResponse::new();
                    response.mut_done().set_id(99);
                    let mut msg = Message::new();
                    msg.union = Some(Message_oneof_union::file_response(response));
                    if wire::write_frame(&mut socket, &msg.write_to_bytes().unwrap()).is_err() { break; }
                }
            });
            let mut connector = plain_file_connector(addr);
            let path = std::env::temp_dir().join(format!("rd-file-progress-{}-{stall_after_metadata}", std::process::id()));
            let file = std::fs::OpenOptions::new().create_new(true).read(true).write(true).open(&path).unwrap();
            std::fs::remove_file(path).unwrap();
            let sink = DownloadSink::new(file.try_clone().unwrap(), 1, 0).unwrap();
            let job = TransferRegistry::default().insert(1, 1).unwrap();
            let start = Instant::now();
            let err = connector.download_file_stream("/qa.bin", sink, &job).unwrap_err();
            let _ = stop.send(());
            peer.join().unwrap();
            assert_eq!(err.kind(), ErrorKind::TimedOut);
            assert!(start.elapsed() < Duration::from_secs(4));
            assert_eq!(file.metadata().unwrap().len(), 0);
        }
    }

    #[test]
    fn upload_revalidates_the_offered_fd_before_advertising_or_authorizing_a_write() {
        use std::fs::{FileTimes, OpenOptions};
        use std::io::Write;
        use std::time::UNIX_EPOCH;

        for phase in ["before_offer", "new_destination", "existing_destination"] {
            let path = std::env::temp_dir().join(format!(
                "rd-file-source-revalidate-{}-{phase}",
                std::process::id(),
            ));
            let mut file = OpenOptions::new()
                .create_new(true)
                .read(true)
                .write(true)
                .open(&path)
                .unwrap();
            std::fs::remove_file(path).unwrap();
            file.write_all(b"initial").unwrap();
            let modified = 1_700_000_123;
            file.set_times(FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(modified)))
                .unwrap();
            let source = UploadSource::file(file.try_clone().unwrap()).unwrap();
            if phase == "before_offer" {
                file.set_len(source.size() + 1).unwrap();
            }
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let peer = thread::spawn(move || {
                let (mut socket, _) = listener.accept().unwrap();
                socket.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
                if phase != "before_offer" {
                    let request: Message =
                        protobuf::parse_from_bytes(&wire::read_frame(&mut socket).unwrap()).unwrap();
                    assert_eq!(request.get_file_action().get_receive().get_total_size(), 7);
                    let offer: Message =
                        protobuf::parse_from_bytes(&wire::read_frame(&mut socket).unwrap()).unwrap();
                    let digest = offer.get_file_response().get_digest();
                    assert_eq!(
                        (digest.get_id(), digest.get_file_size(), digest.get_last_modified()),
                        (1, 7, modified),
                    );
                    // Modify only the timestamp after the valid descriptor has already gone out.
                    file.set_times(
                        FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(modified + 1)),
                    ).unwrap();
                    let mut reply = Message::new();
                    if phase == "existing_destination" {
                        let digest = reply.mut_file_response().mut_digest();
                        digest.set_id(1);
                        digest.set_is_upload(true);
                        digest.set_file_size(12);
                        digest.set_last_modified(modified - 60);
                    } else {
                        let confirm = reply.mut_file_action().mut_send_confirm();
                        confirm.set_id(1);
                        confirm.set_offset_blk(0);
                    }
                    wire::write_frame(&mut socket, &reply.write_to_bytes().unwrap()).unwrap();
                }
                // No advertisement, overwrite confirmation, block or Done at any rejected boundary.
                assert!(matches!(wire::read_frame(&mut socket), Err(e) if e.kind() == ErrorKind::UnexpectedEof));
            });
            let mut connector = plain_file_connector(addr);
            let job = TransferRegistry::default().insert(1, source.size()).unwrap();
            let error = connector
                .upload_file_stream("/selected/file.bin", source, &job, phase == "existing_destination")
                .unwrap_err();
            assert_eq!(error.kind(), ErrorKind::InvalidData, "{phase}");
            assert_eq!(error.to_string(), "upload source changed", "{phase}");
            assert_eq!(job.status.lock().unwrap().0.transferred_bytes, 0);
            assert!(!job.remote_write_started());
            drop(connector);
            peer.join().unwrap();
        }
    }

    #[test]
    fn upload_comparison_checks_every_block_and_file_digest() {
        let mib = std::env::var("RUSTDESK_TRANSFER_BENCH_MIB").ok()
            .map(|n| n.parse::<usize>().unwrap().clamp(1, 100)).unwrap_or(1);
        let measuring = std::env::var_os("RUSTDESK_TRANSFER_BENCH_MIB").is_some();
        for (text, path) in [(false, "/qa.bin"), (true, "/qa.txt"), (true, "/qa.ZIP")] {
            if measuring && path == "/qa.ZIP" { continue; }
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let mut source = vec![b'x'; mib * 1024 * 1024];
            if text {
                for (i, row) in source.chunks_mut(128).enumerate() {
                    let line = format!("record={i} protocol=rustdesk operation=upload source=local result=accepted bytes={}\n", i * 128);
                    for (out, ch) in row.iter_mut().zip(line.as_bytes().iter().cycle()) { *out = *ch; }
                }
            } else {
                rand::rngs::StdRng::seed_from_u64(20261206).fill_bytes(&mut source);
            }
            let size = source.len();
            let expected = Sha256::digest(&source);
            let peer = thread::spawn(move || {
                let (mut socket, _) = listener.accept().unwrap();
                socket.set_read_timeout(Some(Duration::from_secs(15))).unwrap();
                for _ in 0..2 { wire::read_frame(&mut socket).unwrap(); }
                let mut confirm = FileTransferSendConfirmRequest::new();
                confirm.set_id(1);
                let mut action = FileAction::new();
                action.union = Some(FileAction_oneof_union::send_confirm(confirm));
                let mut msg = Message::new();
                msg.union = Some(Message_oneof_union::file_action(action));
                wire::write_frame(&mut socket, &msg.write_to_bytes().unwrap()).unwrap();
                let mut digest = Sha256::new();
                let mut accepted = 0;
                let mut wire_bytes = 0;
                loop {
                    let message: Message = protobuf::parse_from_bytes(&wire::read_frame(&mut socket).unwrap()).unwrap();
                    match message.get_file_response().union.as_ref().unwrap() {
                        FileResponse_oneof_union::block(b) => {
                            assert_eq!(b.get_blk_id() as usize, accepted / 65536);
                            if path == "/qa.ZIP" { assert!(!b.get_compressed()); }
                            let raw = if b.get_compressed() {
                                zstd::bulk::decompress(b.get_data(), 65536).unwrap()
                            } else { b.get_data().to_vec() };
                            assert!(!raw.is_empty() && raw.len() <= 65536);
                            accepted += raw.len();
                            wire_bytes += b.get_data().len();
                            digest.update(raw);
                        }
                        FileResponse_oneof_union::done(_) => break,
                        _ => panic!("unexpected file transfer response"),
                    }
                }
                assert_eq!(accepted, size);
                assert_eq!(digest.finalize(), expected);
                wire_bytes
            });
            let mut conn = plain_file_connector(addr);
            let job = TransferRegistry::default().insert(1, size as u64).unwrap();
            let start = Instant::now();
            conn.upload_file_stream(path, UploadSource::Memory(source), &job, false).unwrap();
            let wire_bytes = peer.join().unwrap();
            println!("file-upload bytes={size} text={text} wire_bytes={wire_bytes} elapsed_ms={}", start.elapsed().as_millis());
        }
    }
}
