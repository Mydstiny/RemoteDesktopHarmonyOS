// g0_lab.rs — G0 lab stubs for the RustDesk SSH / terminal work: port forward
// (G0-2) and native terminal (G0-3) against a REAL controlled device.
//
// These are `#[ignore]` tests. They never run in the normal suite and they never
// run on their own: the user starts them from an environment that can reach a
// RustDesk controlled device (and its rendezvous server), with the target given
// in environment variables. Nothing here reaches the network unless one of the
// two `#[ignore]` tests is asked for by name.
//
// The stubs drive the very code the app will use (`channel::establish`, the
// registry, the gates, the login), so a green lab run is evidence about the
// shipped layer and a red one is evidence about the peer, the server or the
// layer. Besides the verdict of each check, they write observations that decide
// the open questions of the plan: is the server's `signed_pk` present, does the
// peer identity key stay the same between connections, which SSH algorithms does
// the tunnel carry, does zstd occur in terminal output, how does the peer
// answer a resize, a close, an error.
//
// The evidence file never contains a password, token, peer id, host, address,
// service id, terminal output or a whole key fingerprint: only check results,
// codes, counts, timings, algorithm names and a 6-hex-digit tag of key hashes
// (enough to compare two runs, useless as an identifier).
//
// To keep the stubs honest they also run, in the normal suite, against the fake
// device of channel_test_support.rs (see the `self_check` tests at the end).
// Those self-checks prove the stub logic, the JSON writer and the redaction, not
// the real device.

#![allow(dead_code)]

use crate::channel::auth::{AuthChallenge, Secret, KIND_APPROVAL, KIND_PASSWORD, KIND_SECURITY_NOTICE, KIND_TWO_FACTOR};
use crate::channel::error::ChannelErrorCode;
use crate::channel::registry::ChannelRegistry;
use crate::channel::{
    establish, ChannelCredentials, ChannelEvents, ChannelOptions, ChannelPurpose, ChannelRequest,
    ChannelRoute, ChannelSecurity, ChannelSecurityOutcome, ChannelStage, EstablishedChannel,
    OsLogin, PeerPin, RendezvousRoute,
};
use crate::connector::RustDeskConnectionStrategy;
use crate::protocol::message_proto::{
    CloseTerminal, Message, Message_oneof_union, OpenTerminal, ResizeTerminal, TerminalAction,
    TerminalData, TerminalResponse_oneof_union,
};
use protobuf::Message as ProtoMessage;
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

// ---------------------------------------------------------------------------
// Configuration (environment)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LabRoute {
    Relay,
    Direct,
}

pub struct LabConfig {
    pub route: LabRoute,
    /// Rendezvous server `host[:port]` (relay route).
    pub server: String,
    pub server_port: u16,
    pub relay_port: u16,
    pub key: String,
    pub token: String,
    pub shared_access_key: bool,
    pub peer_id: String,
    /// Direct listener `host:port` (direct route).
    pub direct_host: String,
    pub direct_port: u16,
    pub password: String,
    pub request_approval: bool,
    /// One TOTP code to answer a 2FA question with.
    pub totp: String,
    /// The tunnel target on the device's side.
    pub target_host: String,
    pub target_port: u16,
    /// The user accepts sending credentials over an unencrypted channel.
    pub plain_ack: bool,
    pub os_user: String,
    pub os_password: String,
    /// `posix`, `powershell` or `cmd`; empty picks one from the device's platform.
    pub shell: String,
    /// Terminals opened together to probe the device's own limit (0 = skip).
    pub concurrency: u32,
    pub banner_timeout: Duration,
    pub out_path: String,
    /// Free text recorded verbatim: device OS, RustDesk version, sshd state.
    pub note: String,
}

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_default()
}

fn split_host_port(value: &str, default_port: u16) -> Result<(String, u16), String> {
    let value = value.trim();
    if value.is_empty() {
        return Err("empty address".to_string());
    }
    // A WebSocket endpoint is a whole URL; the connector takes it as the host and ignores the port.
    if value.to_ascii_lowercase().starts_with("ws://") || value.to_ascii_lowercase().starts_with("wss://") {
        return Ok((value.to_string(), default_port));
    }
    // [v6]:port, host:port, host
    if let Some(rest) = value.strip_prefix('[') {
        let (host, tail) = rest.split_once(']').ok_or("unterminated [")?;
        let port = match tail.strip_prefix(':') {
            Some(p) => p.parse::<u16>().map_err(|_| "bad port".to_string())?,
            None if tail.is_empty() => default_port,
            None => return Err("bad address".to_string()),
        };
        return Ok((host.to_string(), port));
    }
    match value.rsplit_once(':') {
        Some((host, port)) if !host.contains(':') => {
            Ok((host.to_string(), port.parse::<u16>().map_err(|_| "bad port".to_string())?))
        }
        _ => Ok((value.to_string(), default_port)),
    }
}

impl LabConfig {
    pub fn from_env() -> Result<Self, String> {
        Self::from_lookup(&|name| std::env::var(name).ok())
    }

    pub fn from_lookup(get: &dyn Fn(&str) -> Option<String>) -> Result<Self, String> {
        let var = |name: &str| get(name).unwrap_or_default();
        let flag = |name: &str| matches!(var(name).trim(), "1" | "true" | "yes");
        let route = match var("RD_G0_ROUTE").trim() {
            "relay" | "" => LabRoute::Relay,
            "direct" => LabRoute::Direct,
            other => return Err(format!("RD_G0_ROUTE must be relay or direct, got {other:?}")),
        };
        let (server, server_port) = if route == LabRoute::Relay {
            split_host_port(&var("RD_G0_SERVER"), 21116)
                .map_err(|e| format!("RD_G0_SERVER (host[:port] of the rendezvous server): {e}"))?
        } else {
            (String::new(), 0)
        };
        let (direct_host, direct_port) = if route == LabRoute::Direct {
            split_host_port(&var("RD_G0_DIRECT"), 21118)
                .map_err(|e| format!("RD_G0_DIRECT (host:port of the device's direct listener): {e}"))?
        } else {
            (String::new(), 0)
        };
        let peer_id = var("RD_G0_PEER").trim().to_string();
        if route == LabRoute::Relay && peer_id.is_empty() {
            return Err("RD_G0_PEER (the device's RustDesk id) is required for the relay route".to_string());
        }
        let target_text = var("RD_G0_TARGET");
        let (target_host, target_port) = split_host_port(
            if target_text.trim().is_empty() { "127.0.0.1:22" } else { &target_text },
            22,
        )
        .map_err(|e| format!("RD_G0_TARGET (host:port on the device): {e}"))?;
        let relay_port = match var("RD_G0_RELAY_PORT").trim() {
            "" => 21117,
            text => text.parse::<u16>().map_err(|_| "RD_G0_RELAY_PORT".to_string())?,
        };
        let concurrency = match var("RD_G0_CONCURRENCY").trim() {
            "" => 0,
            text => text.parse::<u32>().map_err(|_| "RD_G0_CONCURRENCY".to_string())?.min(12),
        };
        if !matches!(var("RD_G0_SHELL").trim().to_ascii_lowercase().as_str(), "" | "posix" | "powershell" | "cmd") {
            return Err("RD_G0_SHELL must be posix, powershell or cmd".to_string());
        }
        let banner_ms = match var("RD_G0_BANNER_TIMEOUT_MS").trim() {
            "" => 15_000,
            text => text.parse::<u64>().map_err(|_| "RD_G0_BANNER_TIMEOUT_MS".to_string())?,
        };
        Ok(Self {
            route,
            server,
            server_port,
            relay_port,
            key: var("RD_G0_KEY").trim().to_string(),
            token: var("RD_G0_TOKEN"),
            shared_access_key: flag("RD_G0_SHARED_KEY"),
            peer_id,
            direct_host,
            direct_port,
            password: var("RD_G0_PASSWORD"),
            request_approval: flag("RD_G0_APPROVAL"),
            totp: var("RD_G0_TOTP").trim().to_string(),
            target_host,
            target_port,
            plain_ack: flag("RD_G0_PLAINACK"),
            os_user: var("RD_G0_OS_USER"),
            os_password: var("RD_G0_OS_PASSWORD"),
            shell: var("RD_G0_SHELL").trim().to_ascii_lowercase(),
            concurrency,
            banner_timeout: Duration::from_millis(banner_ms),
            out_path: var("RD_G0_OUT"),
            note: var("RD_G0_NOTE").chars().filter(|c| !c.is_control()).take(200).collect(),
        })
    }

    fn route_for_request(&self) -> ChannelRoute {
        match self.route {
            LabRoute::Relay => ChannelRoute::Rendezvous(RendezvousRoute {
                host: self.server.clone(),
                port: self.server_port,
                relay_fallback_port: self.relay_port,
                relay_override_host: None,
                server_key: Secret::new(&self.key),
                api_token: Secret::new(&self.token),
                peer_id: self.peer_id.clone(),
                shared_access_key: self.shared_access_key,
                strategy: RustDeskConnectionStrategy::ForceRelay,
            }),
            LabRoute::Direct => ChannelRoute::Direct {
                host: self.direct_host.clone(),
                port: self.direct_port,
            },
        }
    }
}

// ---------------------------------------------------------------------------
// Evidence
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq)]
pub enum Json {
    Str(String),
    Num(i64),
    Bool(bool),
    Null,
    List(Vec<Json>),
}

fn json_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            c if (c as u32) < 0x20 => out.push(' '),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

impl Json {
    fn render(&self) -> String {
        match self {
            Json::Str(text) => json_escape(text),
            Json::Num(n) => n.to_string(),
            Json::Bool(b) => b.to_string(),
            Json::Null => "null".to_string(),
            Json::List(items) => {
                format!("[{}]", items.iter().map(Json::render).collect::<Vec<_>>().join(","))
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Verdict {
    Pass,
    Fail,
    /// Not exercised by this stub; needs a person or another tool.
    Open,
    /// Ran, but the result does not decide the question.
    Inconclusive,
}

impl Verdict {
    fn name(&self) -> &'static str {
        match self {
            Verdict::Pass => "pass",
            Verdict::Fail => "fail",
            Verdict::Open => "OPEN",
            Verdict::Inconclusive => "inconclusive",
        }
    }
}

pub struct Report {
    experiment: &'static str,
    route: &'static str,
    checks: Vec<(String, Verdict, String)>,
    observations: Vec<(String, Json)>,
    stages_ms: Vec<(String, i64)>,
    started: Instant,
}

impl Report {
    fn new(experiment: &'static str, config: &LabConfig) -> Self {
        let mut report = Self {
            experiment,
            route: match config.route {
                LabRoute::Relay => "relay",
                LabRoute::Direct => "direct",
            },
            checks: Vec::new(),
            observations: Vec::new(),
            stages_ms: Vec::new(),
            started: Instant::now(),
        };
        report.observe("note", Json::Str(config.note.clone()));
        report
    }

    fn check(&mut self, id: &str, verdict: Verdict, detail: impl Into<String>) {
        let detail = crate::channel::error::sanitize_text(&detail.into(), 160);
        self.checks.push((id.to_string(), verdict, detail));
    }

    fn observe(&mut self, key: &str, value: Json) {
        self.observations.push((key.to_string(), value));
    }

    fn stage(&mut self, name: &str) {
        let elapsed = self.started.elapsed().as_millis() as i64;
        self.stages_ms.push((name.to_string(), elapsed));
    }

    pub fn verdict_of(&self, id: &str) -> Option<&Verdict> {
        self.checks.iter().find(|(check, _, _)| check == id).map(|(_, verdict, _)| verdict)
    }

    pub fn failed(&self) -> Vec<&str> {
        self.checks
            .iter()
            .filter(|(_, verdict, _)| *verdict == Verdict::Fail)
            .map(|(id, _, _)| id.as_str())
            .collect()
    }

    pub fn to_json(&self) -> String {
        let unix = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);
        let checks: Vec<String> = self
            .checks
            .iter()
            .map(|(id, verdict, detail)| {
                format!(
                    "{{\"id\":{},\"verdict\":{},\"detail\":{}}}",
                    json_escape(id),
                    json_escape(verdict.name()),
                    json_escape(detail)
                )
            })
            .collect();
        let observations: Vec<String> = self
            .observations
            .iter()
            .map(|(key, value)| format!("{}:{}", json_escape(key), value.render()))
            .collect();
        let stages: Vec<String> = self
            .stages_ms
            .iter()
            .map(|(name, ms)| format!("{}:{}", json_escape(name), ms))
            .collect();
        format!(
            "{{\"schema\":\"rustdesk-g0-lab/1\",\"experiment\":{},\"route\":{},\"finished_at_unix\":{},\"checks\":[{}],\"observations\":{{{}}},\"stages_ms\":{{{}}}}}\n",
            json_escape(self.experiment),
            json_escape(self.route),
            unix,
            checks.join(","),
            observations.join(","),
            stages.join(",")
        )
    }

    /// Write to `out_path`, or print when it is empty.
    pub fn publish(&self, out_path: &str) {
        let json = self.to_json();
        if out_path.trim().is_empty() {
            println!("G0-EVIDENCE {}", json.trim_end());
        } else {
            std::fs::write(out_path, &json).expect("write the G0 evidence file");
            println!("G0-EVIDENCE written ({} bytes) to the path in RD_G0_OUT", json.len());
        }
    }
}

/// A short tag of a key hash: enough to compare runs, useless as an identifier.
fn key_tag(bytes: &[u8]) -> String {
    Sha256::digest(bytes)[..3].iter().map(|b| format!("{b:02x}")).collect()
}

// ---------------------------------------------------------------------------
// Events: record, and answer the questions the config allows
// ---------------------------------------------------------------------------

struct LabEvents {
    registry: Arc<ChannelRegistry>,
    connection_id: u64,
    totp: Mutex<Option<String>>,
    plain_ack: bool,
    stages: Mutex<Vec<ChannelStage>>,
    questions: Mutex<Vec<&'static str>>,
    security: Mutex<Option<ChannelSecurityOutcome>>,
}

impl LabEvents {
    fn new(registry: &Arc<ChannelRegistry>, connection_id: u64, config: &LabConfig) -> Self {
        Self {
            registry: Arc::clone(registry),
            connection_id,
            totp: Mutex::new(if config.totp.is_empty() { None } else { Some(config.totp.clone()) }),
            plain_ack: config.plain_ack,
            stages: Mutex::new(Vec::new()),
            questions: Mutex::new(Vec::new()),
            security: Mutex::new(None),
        }
    }
}

impl ChannelEvents for LabEvents {
    fn progress(&self, stage: ChannelStage) {
        self.stages.lock().unwrap().push(stage);
    }

    fn auth_challenge(&self, challenge: &AuthChallenge) {
        let (name, answer): (&'static str, Option<String>) = match challenge.kind {
            KIND_PASSWORD => ("password", None),
            KIND_TWO_FACTOR => ("two_factor", self.totp.lock().unwrap().take()),
            KIND_APPROVAL => ("approval", Some(String::new())),
            KIND_SECURITY_NOTICE => ("security_notice", if self.plain_ack { Some(String::new()) } else { None }),
            _ => ("unknown", None),
        };
        self.questions.lock().unwrap().push(name);
        if let Some(value) = answer {
            let _ = self.registry.submit_auth(self.connection_id, challenge.challenge_id, challenge.kind, &value);
        }
    }

    fn channel_security(&self, outcome: &ChannelSecurityOutcome) {
        *self.security.lock().unwrap() = Some(*outcome);
    }
}

fn describe_stages(stages: &[ChannelStage]) -> Json {
    Json::List(stages.iter().map(|stage| Json::Str(format!("{stage:?}"))).collect())
}

fn record_security(report: &mut Report, events: &LabEvents) {
    if let Some(outcome) = *events.security.lock().unwrap() {
        report.observe("channel_encrypted", Json::Bool(outcome.encrypted));
        report.observe("peer_identity_verified", Json::Bool(outcome.verified));
        report.observe(
            "identity_key_tag",
            outcome.identity_pk.map_or(Json::Null, |pk| Json::Str(key_tag(&pk))),
        );
    }
    report.observe(
        "questions_asked",
        Json::List(events.questions.lock().unwrap().iter().map(|q| Json::Str((*q).to_string())).collect()),
    );
    report.observe("stages", describe_stages(&events.stages.lock().unwrap()));
}

fn record_failure(report: &mut Report, id: &str, error: &crate::channel::error::ChannelError) {
    report.check(id, Verdict::Fail, format!("{} ({})", error.code.name(), error.detail));
    report.observe("failure_code", Json::Str(error.code.name().to_string()));
    report.observe("failure_code_value", Json::Num(i64::from(error.code.value())));
}

// ---------------------------------------------------------------------------
// G0-2: port forward and SSH
// ---------------------------------------------------------------------------

fn port_forward_request(config: &LabConfig, connection_id: u64) -> ChannelRequest {
    ChannelRequest {
        connection_id,
        purpose: ChannelPurpose::PortForward {
            host: config.target_host.clone(),
            port: config.target_port,
        },
        security: ChannelSecurity::AllowUnverified,
        route: config.route_for_request(),
        credentials: ChannelCredentials {
            password: Secret::new(&config.password),
            request_approval: config.request_approval,
        },
        options: ChannelOptions {
            allow_interactive_auth: !config.totp.is_empty() || config.request_approval || config.plain_ack,
            allow_unverified_login: config.plain_ack,
        },
        pin: PeerPin::NotApplicable,
        timeouts: crate::channel::login::LoginTimeouts::default(),
    }
}

// --- the least SSH that proves the tunnel carries a real SSH session ---------

fn ssh_string(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u32).to_be_bytes());
    out.extend_from_slice(bytes);
}

/// RFC 4253 binary packet before any encryption (block size 8, no MAC).
fn ssh_packet(payload: &[u8]) -> Vec<u8> {
    let mut padding = 8 - ((payload.len() + 5) % 8);
    if padding < 4 {
        padding += 8;
    }
    let mut out = Vec::new();
    out.extend_from_slice(&((payload.len() + padding + 1) as u32).to_be_bytes());
    out.push(padding as u8);
    out.extend_from_slice(payload);
    out.extend(std::iter::repeat(0u8).take(padding));
    out
}

fn our_kexinit() -> Vec<u8> {
    let mut payload = vec![20u8];
    payload.extend_from_slice(&[0x42; 16]);
    for list in [
        "curve25519-sha256,curve25519-sha256@libssh.org",
        "ssh-ed25519,rsa-sha2-512,rsa-sha2-256,ecdsa-sha2-nistp256",
        "aes128-ctr",
        "aes128-ctr",
        "hmac-sha2-256",
        "hmac-sha2-256",
        "none",
        "none",
        "",
        "",
    ] {
        ssh_string(&mut payload, list.as_bytes());
    }
    payload.push(0);
    payload.extend_from_slice(&0u32.to_be_bytes());
    payload
}

struct SshReader<'a> {
    stream: &'a mut crate::peer_stream::PeerStream,
    buffer: Vec<u8>,
    deadline: Instant,
}

impl SshReader<'_> {
    fn fill(&mut self, want: usize) -> Result<(), String> {
        while self.buffer.len() < want {
            let remaining = self.deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                return Err("timeout".to_string());
            }
            self.stream
                .set_read_timeout(Some(remaining.min(Duration::from_millis(500))))
                .map_err(|e| e.to_string())?;
            let mut chunk = [0u8; 4096];
            match self.stream.read(&mut chunk) {
                Ok(0) => return Err("peer closed".to_string()),
                Ok(n) => self.buffer.extend_from_slice(&chunk[..n]),
                Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
                Err(e) => return Err(format!("{:?}", e.kind())),
            }
        }
        Ok(())
    }

    /// Lines until one starts with "SSH-" (RFC 4253 allows text before it).
    fn banner(&mut self) -> Result<String, String> {
        loop {
            if let Some(end) = self.buffer.iter().position(|b| *b == b'\n') {
                let line: Vec<u8> = self.buffer.drain(..=end).collect();
                let text = String::from_utf8_lossy(&line).trim_end().to_string();
                if text.starts_with("SSH-") {
                    return Ok(text);
                }
                if self.buffer.len() > 64 * 1024 {
                    return Err("no banner in the first 64 KiB".to_string());
                }
                continue;
            }
            if self.buffer.len() > 64 * 1024 {
                return Err("no banner in the first 64 KiB".to_string());
            }
            let have = self.buffer.len();
            self.fill(have + 1)?;
        }
    }

    /// One unencrypted packet's payload.
    fn packet(&mut self) -> Result<Vec<u8>, String> {
        self.fill(5)?;
        let length = u32::from_be_bytes([self.buffer[0], self.buffer[1], self.buffer[2], self.buffer[3]]) as usize;
        if !(5..=35_000).contains(&length) {
            return Err("implausible packet length".to_string());
        }
        self.fill(4 + length)?;
        let padding = self.buffer[4] as usize;
        let payload = self.buffer[5..4 + length - padding].to_vec();
        self.buffer.drain(..4 + length);
        Ok(payload)
    }
}

fn read_name_lists(payload: &[u8]) -> Option<Vec<String>> {
    // 20, cookie(16), then ten name-lists.
    let mut pos = 17usize;
    let mut lists = Vec::new();
    for _ in 0..10 {
        let len = u32::from_be_bytes(payload.get(pos..pos + 4)?.try_into().ok()?) as usize;
        pos += 4;
        lists.push(String::from_utf8_lossy(payload.get(pos..pos + len)?).to_string());
        pos += len;
    }
    Some(lists)
}

pub struct SshProbe {
    pub banner: String,
    pub kex_algorithms: Vec<String>,
    pub host_key_algorithms: Vec<String>,
    pub host_key_type: Option<String>,
    pub host_key_tag: Option<String>,
    pub stopped_at: &'static str,
}

/// Banner, KEXINIT and (best effort) the ECDH reply that carries the host key.
/// The signature is not verified: this proves the tunnel moves a real SSH key
/// exchange in both directions, not the device's identity.
pub fn probe_ssh(
    stream: &mut crate::peer_stream::PeerStream,
    residual: Vec<u8>,
    timeout: Duration,
) -> Result<SshProbe, String> {
    let deadline = Instant::now() + timeout;
    let mut reader = SshReader { stream, buffer: residual, deadline };
    let banner = reader.banner()?;
    let mut probe = SshProbe {
        banner: banner.chars().filter(|c| !c.is_control()).take(80).collect(),
        kex_algorithms: Vec::new(),
        host_key_algorithms: Vec::new(),
        host_key_type: None,
        host_key_tag: None,
        stopped_at: "banner",
    };
    // Our banner and KEXINIT go out together; the peer's KEXINIT follows its banner.
    let client_kexinit = our_kexinit();
    let mut hello = b"SSH-2.0-RDLab_G0\r\n".to_vec();
    hello.extend_from_slice(&ssh_packet(&client_kexinit));
    reader.stream.write_all(&hello).map_err(|e| format!("write banner: {:?}", e.kind()))?;
    reader.stream.flush().map_err(|e| format!("flush: {:?}", e.kind()))?;

    let server_kexinit = loop {
        let payload = reader.packet()?;
        match payload.first() {
            Some(20) => break payload,
            Some(2) | Some(4) => continue, // IGNORE, DEBUG
            Some(other) => return Err(format!("unexpected message {other} before KEXINIT")),
            None => return Err("empty packet".to_string()),
        }
    };
    let lists = read_name_lists(&server_kexinit).ok_or("malformed KEXINIT")?;
    probe.kex_algorithms = lists[0].split(',').map(str::to_string).collect();
    probe.host_key_algorithms = lists[1].split(',').map(str::to_string).collect();
    probe.stopped_at = "kexinit";

    if !probe.kex_algorithms.iter().any(|a| a == "curve25519-sha256" || a == "curve25519-sha256@libssh.org") {
        return Ok(probe);
    }
    // KEX_ECDH_INIT (30) with a fresh X25519 key; the reply (31) starts with the host key blob.
    let secret = x25519_dalek::EphemeralSecret::random_from_rng(rand::rngs::OsRng);
    let public = x25519_dalek::PublicKey::from(&secret);
    let mut init = vec![30u8];
    ssh_string(&mut init, public.as_bytes());
    reader
        .stream
        .write_all(&ssh_packet(&init))
        .map_err(|e| format!("write ecdh init: {:?}", e.kind()))?;
    loop {
        let payload = reader.packet()?;
        match payload.first() {
            Some(31) => {
                let len = u32::from_be_bytes(payload.get(1..5).ok_or("short reply")?.try_into().unwrap()) as usize;
                let blob = payload.get(5..5 + len).ok_or("short host key")?;
                let type_len = u32::from_be_bytes(blob.get(0..4).ok_or("short blob")?.try_into().unwrap()) as usize;
                let key_type = String::from_utf8_lossy(blob.get(4..4 + type_len).ok_or("short type")?).to_string();
                probe.host_key_type = Some(key_type.chars().take(40).collect());
                probe.host_key_tag = Some(key_tag(blob));
                probe.stopped_at = "host_key";
                return Ok(probe);
            }
            Some(2) | Some(4) => continue,
            Some(other) => return Err(format!("unexpected message {other} during key exchange")),
            None => return Err("empty packet".to_string()),
        }
    }
}

/// G0-2 against one device. `Report` carries every observation; callers decide
/// how to treat failures.
pub fn run_port_forward_lab(config: &LabConfig) -> Report {
    let mut report = Report::new("port_forward", config);
    let registry = ChannelRegistry::new(4, 8);
    let connection_id = 910_001;
    let events = LabEvents::new(&registry, connection_id, config);
    report.stage("start");
    let channel = match establish(&registry, port_forward_request(config, connection_id), &events) {
        Ok(channel) => channel,
        Err(error) => {
            report.stage("failed");
            record_security(&mut report, &events);
            record_failure(&mut report, "G0-2.login", &error);
            return report;
        }
    };
    report.stage("logged_in");
    record_security(&mut report, &events);
    report.check("G0-2.login", Verdict::Pass, "tunnel login accepted");
    report.observe("peer_platform", Json::Str(channel.peer.platform.clone()));
    report.observe("peer_version", Json::Str(channel.peer.version.clone()));
    report.observe("peer_info_present", Json::Bool(channel.peer.peer_info_present));
    let encrypted = channel.security.encrypted;
    report.check(
        "G0-2.channel",
        Verdict::Pass,
        if encrypted { "encrypted, identity verified" } else { "unencrypted (plain acknowledged)" },
    );

    let (mut parts, _slot) = match channel.into_port_forward_raw() {
        Ok(parts) => parts,
        Err(error) => {
            report.check("G0-2.raw_switch", Verdict::Fail, format!("{:?}", error.kind()));
            return report;
        }
    };
    report.observe("residual_bytes_after_login", Json::Num(parts.residual.len() as i64));
    report.stage("raw");
    match probe_ssh(&mut parts.stream, std::mem::take(&mut parts.residual), config.banner_timeout) {
        Ok(probe) => {
            report.stage("ssh_probe");
            report.observe("ssh_banner", Json::Str(probe.banner.clone()));
            report.check("G0-2.banner", Verdict::Pass, "SSH banner received through the tunnel");
            report.observe(
                "ssh_kex_algorithms_count",
                Json::Num(probe.kex_algorithms.len() as i64),
            );
            report.observe(
                "ssh_host_key_algorithms",
                Json::List(probe.host_key_algorithms.iter().take(12).map(|a| Json::Str(a.clone())).collect()),
            );
            match (&probe.host_key_type, &probe.host_key_tag) {
                (Some(kind), Some(tag)) => {
                    report.observe("ssh_host_key_type", Json::Str(kind.clone()));
                    report.observe("ssh_host_key_tag", Json::Str(tag.clone()));
                    report.check(
                        "G0-2.host_key",
                        Verdict::Pass,
                        "KEXINIT exchanged and the ECDH reply carried a host key (signature not verified here)",
                    );
                }
                _ => report.check(
                    "G0-2.host_key",
                    Verdict::Inconclusive,
                    format!("stopped at {}", probe.stopped_at),
                ),
            }
        }
        Err(reason) => {
            report.stage("ssh_probe_failed");
            report.check("G0-2.banner", Verdict::Fail, reason);
        }
    }
    // What this stub cannot decide.
    report.check("G0-2.libssh2_host_key_flow", Verdict::Open, "the app's own host key confirmation runs in work package T");
    report
}

// ---------------------------------------------------------------------------
// G0-3: terminal
// ---------------------------------------------------------------------------

fn terminal_request(config: &LabConfig, connection_id: u64, pin: PeerPin) -> ChannelRequest {
    ChannelRequest {
        connection_id,
        purpose: ChannelPurpose::Terminal {
            service_id: None,
            os_login: if config.os_user.is_empty() {
                None
            } else {
                Some(OsLogin { username: config.os_user.clone(), password: Secret::new(&config.os_password) })
            },
        },
        security: ChannelSecurity::RequireVerified,
        route: config.route_for_request(),
        credentials: ChannelCredentials {
            password: Secret::new(&config.password),
            request_approval: config.request_approval,
        },
        options: ChannelOptions {
            allow_interactive_auth: !config.totp.is_empty() || config.request_approval,
            allow_unverified_login: false,
        },
        pin,
        timeouts: crate::channel::login::LoginTimeouts::default(),
    }
}

const TERMINAL_OUTPUT_LIMIT: usize = 4 * 1024 * 1024;

/// The command syntax of the shell the device starts. Every command prints a
/// marker the shell itself computes (so an echo of the typed keys cannot satisfy
/// a check) and ends with a carriage return, as a keyboard would.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShellKind {
    Posix,
    PowerShell,
    Cmd,
}

impl ShellKind {
    pub fn choose(override_name: &str, platform: &str) -> Self {
        match override_name {
            "powershell" => Self::PowerShell,
            "cmd" => Self::Cmd,
            "posix" => Self::Posix,
            _ if platform.to_ascii_lowercase().contains("windows") => Self::PowerShell,
            _ => Self::Posix,
        }
    }

    /// Prints `RDLAB_42`.
    fn marker_command(self) -> &'static [u8] {
        match self {
            Self::Posix => b"echo RDLAB_$((6*7))\r",
            Self::PowerShell => b"echo RDLAB_$(6*7)\r",
            Self::Cmd => b"cmd /v:on /c \"set /a x=6*7 >nul & echo RDLAB_!x!\"\r",
        }
    }

    /// Prints a few hundred lines, then `RDLAB_DONE_2`.
    fn burst_command(self) -> &'static [u8] {
        match self {
            Self::Posix => b"i=0; while [ $i -lt 400 ]; do echo RDLAB_BURST_${i}_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx; i=$((i+1)); done; echo RDLAB_DONE_$((1+1))\r",
            Self::PowerShell => b"1..400 | ForEach-Object { \"RDLAB_BURST_$($_)_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\" }; echo RDLAB_DONE_$(1+1)\r",
            Self::Cmd => b"for /l %i in (1,1,400) do @echo RDLAB_BURST_%i_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\r",
        }
    }

    fn burst_done_marker(self) -> &'static [u8] {
        match self {
            Self::Cmd => b"RDLAB_BURST_400_",
            _ => b"RDLAB_DONE_2",
        }
    }

    fn after_resize_command(self) -> &'static [u8] {
        b"echo RDLAB_AFTER_RESIZE\r"
    }

    fn unknown_command(self) -> &'static [u8] {
        b"rdlab-no-such-command-g0\r"
    }
}

fn terminal_message(action: crate::protocol::message_proto::TerminalAction) -> Vec<u8> {
    let mut message = Message::new();
    message.set_terminal_action(action);
    message.write_to_bytes().unwrap()
}

fn open_action(rows: u32, cols: u32) -> TerminalAction {
    let mut open = OpenTerminal::new();
    open.set_terminal_id(0);
    open.set_rows(rows);
    open.set_cols(cols);
    let mut action = TerminalAction::new();
    action.set_open(open);
    action
}

fn data_action(bytes: &[u8]) -> TerminalAction {
    let mut data = TerminalData::new();
    data.set_terminal_id(0);
    data.set_data(bytes.to_vec());
    data.set_compressed(false); // input is never compressed
    let mut action = TerminalAction::new();
    action.set_data(data);
    action
}

fn resize_action(rows: u32, cols: u32) -> TerminalAction {
    let mut resize = ResizeTerminal::new();
    resize.set_terminal_id(0);
    resize.set_rows(rows);
    resize.set_cols(cols);
    let mut action = TerminalAction::new();
    action.set_resize(resize);
    action
}

fn close_action() -> TerminalAction {
    let mut close = CloseTerminal::new();
    close.set_terminal_id(0);
    let mut action = TerminalAction::new();
    action.set_close(close);
    action
}

/// Decompress one output chunk, bounded (4 MiB).
fn bounded_zstd(data: &[u8]) -> Result<Vec<u8>, String> {
    let mut decoder = zstd::stream::read::Decoder::new(data).map_err(|e| e.to_string())?;
    decoder.window_log_max(23).map_err(|e| e.to_string())?;
    let mut limited = decoder.take((TERMINAL_OUTPUT_LIMIT + 1) as u64);
    let mut out = Vec::new();
    limited.read_to_end(&mut out).map_err(|e| e.to_string())?;
    if out.len() > TERMINAL_OUTPUT_LIMIT {
        return Err("decompressed output over the limit".to_string());
    }
    Ok(out)
}

#[derive(Default)]
struct TerminalTraffic {
    output: Vec<u8>,
    data_frames: u32,
    compressed_frames: u32,
    opened: Option<(bool, u32, bool)>, // success, pid != 0 counted as present, service_id present
    persistent_sessions: u32,
    errors: Vec<String>,
    closed: Option<i32>,
    other_frames: u32,
    ended: Option<String>,
}

/// Read terminal messages for up to `wait` or until `done` says so.
fn pump_terminal(
    crypto: &mut crate::crypto_channel::CryptoChannel,
    traffic: &mut TerminalTraffic,
    wait: Duration,
    mut done: impl FnMut(&TerminalTraffic) -> bool,
) {
    let deadline = Instant::now() + wait;
    let _ = crypto.set_read_timeout(Some(Duration::from_millis(200)));
    while Instant::now() < deadline && !done(traffic) {
        let payload = match crypto.recv() {
            Ok(payload) => payload,
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue,
            Err(e) => {
                traffic.ended = Some(format!("{:?}", e.kind()));
                return;
            }
        };
        let Ok(message) = protobuf::parse_from_bytes::<Message>(&payload) else {
            traffic.other_frames += 1;
            continue;
        };
        match message.union {
            Some(Message_oneof_union::test_delay(delay)) => {
                let mut echo = Message::new();
                echo.set_test_delay(delay);
                let _ = crypto.send(&echo.write_to_bytes().unwrap());
            }
            Some(Message_oneof_union::terminal_response(response)) => match response.union {
                Some(TerminalResponse_oneof_union::opened(opened)) => {
                    traffic.opened = Some((
                        opened.get_success(),
                        u32::from(opened.get_pid() != 0),
                        !opened.get_service_id().is_empty(),
                    ));
                    traffic.persistent_sessions = opened.get_persistent_sessions().len() as u32;
                    if !opened.get_success() {
                        traffic.errors.push(crate::channel::error::sanitize_text(opened.get_message(), 120));
                    }
                }
                Some(TerminalResponse_oneof_union::data(data)) => {
                    traffic.data_frames += 1;
                    let bytes = if data.get_compressed() {
                        traffic.compressed_frames += 1;
                        match bounded_zstd(data.get_data()) {
                            Ok(bytes) => bytes,
                            Err(reason) => {
                                traffic.errors.push(format!("zstd: {reason}"));
                                continue;
                            }
                        }
                    } else {
                        data.get_data().to_vec()
                    };
                    if traffic.output.len() + bytes.len() <= TERMINAL_OUTPUT_LIMIT {
                        traffic.output.extend_from_slice(&bytes);
                    }
                }
                Some(TerminalResponse_oneof_union::closed(closed)) => {
                    traffic.closed = Some(closed.get_exit_code());
                }
                Some(TerminalResponse_oneof_union::error(error)) => {
                    traffic.errors.push(crate::channel::error::sanitize_text(error.get_message(), 120));
                }
                None => traffic.other_frames += 1,
            },
            _ => traffic.other_frames += 1,
        }
    }
}

fn contains(haystack: &[u8], needle: &[u8]) -> bool {
    !needle.is_empty() && haystack.windows(needle.len()).any(|window| window == needle)
}

/// One terminal session. Returns the identity key tag when the channel opened.
fn terminal_session(config: &LabConfig, report: &mut Report, connection_id: u64, label: &str) -> Option<String> {
    let registry = ChannelRegistry::new(4, 8);
    let events = LabEvents::new(&registry, connection_id, config);
    let started = Instant::now();
    let channel: EstablishedChannel =
        match establish(&registry, terminal_request(config, connection_id, PeerPin::FirstUse), &events) {
            Ok(channel) => channel,
            Err(error) => {
                record_security(report, &events);
                if error.code == ChannelErrorCode::RequiresVerifiedChannel {
                    // The statistic the plan asks for: this server/route gave no verifiable identity.
                    report.observe("signed_pk_usable", Json::Bool(false));
                    report.observe("gate_reason", Json::Str(error.detail.clone()));
                }
                record_failure(report, &format!("G0-3.{label}.login"), &error);
                return None;
            }
        };
    report.stage(&format!("{label}_logged_in"));
    report.observe("signed_pk_usable", Json::Bool(true));
    record_security(report, &events);
    let tag = channel.security.identity_pk.map(|pk| key_tag(&pk));
    report.check(&format!("G0-3.{label}.gate"), Verdict::Pass, "encrypted channel with a verified identity");
    report.observe(&format!("{label}_login_ms"), Json::Num(started.elapsed().as_millis() as i64));
    report.observe("peer_platform", Json::Str(channel.peer.platform.clone()));
    report.observe("peer_version", Json::Str(channel.peer.version.clone()));
    report.observe("features_terminal", Json::Bool(channel.peer.terminal_supported));
    if !channel.peer.terminal_supported {
        report.check(&format!("G0-3.{label}.open"), Verdict::Fail, "PeerInfo.features.terminal is false (unsupported device or version)");
        return tag;
    }

    let shell = ShellKind::choose(&config.shell, &channel.peer.platform);
    report.observe("shell_kind", Json::Str(format!("{shell:?}")));
    let (mut crypto, _peer, _slot) = channel.into_terminal().expect("terminal channel");
    let mut traffic = TerminalTraffic::default();
    if crypto.send(&terminal_message(open_action(24, 80))).is_err() {
        report.check(&format!("G0-3.{label}.open"), Verdict::Fail, "could not send OpenTerminal");
        return tag;
    }
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(10), |t| t.opened.is_some() || !t.errors.is_empty());
    match traffic.opened {
        Some((true, pid_present, service_present)) => {
            report.check(&format!("G0-3.{label}.open"), Verdict::Pass, "TerminalOpened success");
            report.observe("opened_pid_present", Json::Bool(pid_present == 1));
            report.observe("opened_service_id_present", Json::Bool(service_present));
            report.observe("opened_persistent_sessions", Json::Num(i64::from(traffic.persistent_sessions)));
        }
        Some((false, _, _)) => {
            report.check(&format!("G0-3.{label}.open"), Verdict::Fail, format!("TerminalOpened failure: {}", traffic.errors.join(" | ")));
            return tag;
        }
        None => {
            report.check(
                &format!("G0-3.{label}.open"),
                Verdict::Fail,
                format!("no TerminalOpened ({})", if traffic.errors.is_empty() { "silence".to_string() } else { traffic.errors.join(" | ") }),
            );
            return tag;
        }
    }

    // Input and output. The marker is computed by the shell, so an echo of our own
    // keystrokes cannot satisfy the check.
    let _ = crypto.send(&terminal_message(data_action(shell.marker_command())));
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(10), |t| contains(&t.output, b"RDLAB_42"));
    report.check(
        &format!("G0-3.{label}.io"),
        if contains(&traffic.output, b"RDLAB_42") { Verdict::Pass } else { Verdict::Fail },
        "shell arithmetic marker through the terminal",
    );
    report.observe("output_frames", Json::Num(i64::from(traffic.data_frames)));
    report.observe("output_compressed_frames", Json::Num(i64::from(traffic.compressed_frames)));
    report.observe("output_bytes", Json::Num(traffic.output.len() as i64));

    // A burst, to see whether the device ever compresses (informational).
    let burst_before = traffic.compressed_frames;
    let _ = crypto.send(&terminal_message(data_action(shell.burst_command())));
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(8), |t| contains(&t.output, shell.burst_done_marker()));
    report.observe("zstd_seen_in_burst", Json::Bool(traffic.compressed_frames > burst_before));
    report.check(
        &format!("G0-3.{label}.zstd"),
        if traffic.compressed_frames > 0 { Verdict::Pass } else { Verdict::Inconclusive },
        if traffic.compressed_frames > 0 { "compressed output decoded within bounds" } else { "no compressed frame occurred on this device" },
    );

    // Resize: no answer expected; the check is that the connection stays healthy.
    let _ = crypto.send(&terminal_message(resize_action(40, 120)));
    let _ = crypto.send(&terminal_message(data_action(shell.after_resize_command())));
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(8), |t| contains(&t.output, b"RDLAB_AFTER_RESIZE"));
    report.check(
        &format!("G0-3.{label}.resize"),
        if contains(&traffic.output, b"RDLAB_AFTER_RESIZE") { Verdict::Pass } else { Verdict::Fail },
        "terminal still answers after a resize",
    );

    // A command that fails, to record the device's error behaviour.
    let _ = crypto.send(&terminal_message(data_action(shell.unknown_command())));
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(4), |t| !t.errors.is_empty());
    report.observe("terminal_errors_seen", Json::Num(traffic.errors.len() as i64));
    if let Some(first) = traffic.errors.first() {
        report.observe("first_terminal_error_text", Json::Str(first.clone()));
    }

    // Close.
    let _ = crypto.send(&terminal_message(close_action()));
    pump_terminal(&mut crypto, &mut traffic, Duration::from_secs(8), |t| t.closed.is_some() || t.ended.is_some());
    match (traffic.closed, &traffic.ended) {
        (Some(code), _) => {
            report.check(&format!("G0-3.{label}.close"), Verdict::Pass, "TerminalClosed received");
            report.observe("closed_exit_code", Json::Num(i64::from(code)));
        }
        (None, Some(reason)) => report.check(
            &format!("G0-3.{label}.close"),
            Verdict::Inconclusive,
            format!("the device ended the connection without TerminalClosed ({reason})"),
        ),
        (None, None) => report.check(&format!("G0-3.{label}.close"), Verdict::Fail, "no TerminalClosed and the connection stayed up"),
    }
    tag
}

pub fn run_terminal_lab(config: &LabConfig) -> Report {
    let mut report = Report::new("terminal", config);
    report.stage("start");
    let first = terminal_session(config, &mut report, 920_001, "first");
    if let Some(first_tag) = first {
        // Stability of the peer identity key across connections (decides D7).
        let second = terminal_session(config, &mut report, 920_002, "second");
        match second {
            Some(second_tag) => {
                report.observe("identity_key_stable_between_connections", Json::Bool(first_tag == second_tag));
                report.check(
                    "G0-3.identity_stable",
                    if first_tag == second_tag { Verdict::Pass } else { Verdict::Fail },
                    "peer identity key compared between two connections",
                );
            }
            None => report.check("G0-3.identity_stable", Verdict::Inconclusive, "second connection did not open"),
        }
    }
    if config.concurrency > 0 {
        concurrency_probe(config, &mut report);
    }
    report.check(
        "G0-3.session_id_reconnect",
        Verdict::Open,
        "the effect of session_id on password-less reconnects is not exercised by this stub (it always sends session_id 0)",
    );
    report
}

/// Open up to N terminals on one device and record where the device pushes back.
fn concurrency_probe(config: &LabConfig, report: &mut Report) {
    let registry = ChannelRegistry::new(16, 16);
    let mut held = Vec::new();
    let mut refused_at: Option<u32> = None;
    let mut refusal = String::new();
    for index in 0..config.concurrency {
        let connection_id = 930_000 + u64::from(index);
        let events = LabEvents::new(&registry, connection_id, config);
        match establish(&registry, terminal_request(config, connection_id, PeerPin::FirstUse), &events) {
            Ok(channel) => held.push(channel),
            Err(error) => {
                refused_at = Some(index);
                refusal = format!("{} ({})", error.code.name(), error.detail);
                break;
            }
        }
    }
    report.observe("concurrent_channels_opened", Json::Num(held.len() as i64));
    report.observe("concurrency_refused_at", refused_at.map_or(Json::Null, |index| Json::Num(i64::from(index))));
    report.check(
        "G0-3.concurrency",
        if refused_at.is_none() { Verdict::Pass } else { Verdict::Inconclusive },
        if refused_at.is_none() {
            format!("{} terminals open together", held.len())
        } else {
            format!("the device refused connection {}: {refusal}", held.len() + 1)
        },
    );
    drop(held);
}

// ---------------------------------------------------------------------------
// The two ignored lab tests
// ---------------------------------------------------------------------------

const LAB_HELP: &str = "G0 lab: set RD_G0_* for a controlled test device";

#[test]
#[ignore = "needs a real RustDesk controlled device; run by hand (see the G0 runbook)"]
fn g0_2_port_forward_against_a_real_device() {
    let config = LabConfig::from_env().unwrap_or_else(|e| panic!("{LAB_HELP}: {e}"));
    let report = run_port_forward_lab(&config);
    report.publish(&config.out_path);
    assert!(report.failed().is_empty(), "failed checks: {:?}", report.failed());
}

#[test]
#[ignore = "needs a real RustDesk controlled device; run by hand (see the G0 runbook)"]
fn g0_3_terminal_against_a_real_device() {
    let config = LabConfig::from_env().unwrap_or_else(|e| panic!("{LAB_HELP}: {e}"));
    let report = run_terminal_lab(&config);
    report.publish(&config.out_path);
    assert!(report.failed().is_empty(), "failed checks: {:?}", report.failed());
}

// ---------------------------------------------------------------------------
// Self-checks against the fake device (normal suite)
// ---------------------------------------------------------------------------

#[cfg(test)]
mod self_check {
    use super::*;
    use crate::channel_test_support::*;
    use crate::protocol::message_proto::{
        TerminalClosed, TerminalData, TerminalOpened, TerminalResponse,
    };
    use crate::protocol::rendezvous_proto::ConnType;
    use std::collections::HashMap;
    use std::thread;

    const PEER: &str = "445566778";
    const PASSWORD: &str = "lab-self-check-password";
    const NOTE: &str = "self-check note";

    fn lookup(map: HashMap<&'static str, String>) -> impl Fn(&str) -> Option<String> {
        move |name| map.get(name).cloned()
    }

    // ---- a fake sshd: banner, KEXINIT, ECDH reply with a fabricated host key ----

    fn fake_ssh(io: &mut PeerIo, extra_before_banner: bool, host_key: &[u8]) {
        if extra_before_banner {
            io.send_raw(b"welcome notice before the banner\r\n");
        }
        io.send_raw(b"SSH-2.0-FakeSshd_1.0\r\n");
        let mut server_payload = vec![20u8];
        server_payload.extend_from_slice(&[7u8; 16]);
        for list in [
            "curve25519-sha256,ecdh-sha2-nistp256",
            "ssh-ed25519,rsa-sha2-512",
            "aes128-ctr", "aes128-ctr", "hmac-sha2-256", "hmac-sha2-256", "none", "none", "", "",
        ] {
            ssh_string(&mut server_payload, list.as_bytes());
        }
        server_payload.push(0);
        server_payload.extend_from_slice(&0u32.to_be_bytes());
        io.send_raw(&ssh_packet(&server_payload));
        // Read the client's banner line and KEXINIT, then its ECDH init; answer with the host key.
        let mut buffer = Vec::new();
        let mut byte = [0u8; 1];
        io.stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        while !buffer.ends_with(b"\r\n") {
            io.stream.read_exact(&mut byte).unwrap();
            buffer.push(byte[0]);
        }
        assert_eq!(buffer, b"SSH-2.0-RDLab_G0\r\n");
        let read_packet = |io: &mut PeerIo| -> Vec<u8> {
            let mut head = [0u8; 4];
            io.stream.read_exact(&mut head).unwrap();
            let length = u32::from_be_bytes(head) as usize;
            let mut rest = vec![0u8; length];
            io.stream.read_exact(&mut rest).unwrap();
            let padding = rest[0] as usize;
            assert!(padding >= 4 && (4 + length) % 8 == 0, "RFC 4253 packet framing");
            rest[1..length - padding].to_vec()
        };
        let kexinit = read_packet(io);
        assert_eq!(kexinit[0], 20);
        let lists = read_name_lists(&kexinit).expect("client KEXINIT parses");
        assert!(lists[0].contains("curve25519-sha256"));
        let init = read_packet(io);
        assert_eq!(init[0], 30);
        assert_eq!(u32::from_be_bytes(init[1..5].try_into().unwrap()), 32);
        let mut reply = vec![31u8];
        ssh_string(&mut reply, host_key);
        ssh_string(&mut reply, &[9u8; 32]);
        ssh_string(&mut reply, b"signature-not-checked");
        io.send_raw(&ssh_packet(&reply));
    }

    fn host_key_blob() -> Vec<u8> {
        let mut blob = Vec::new();
        ssh_string(&mut blob, b"ssh-ed25519");
        ssh_string(&mut blob, &[0xab; 32]);
        blob
    }

    struct World {
        server_key: ed25519_dalek::SigningKey,
        hbbs: FakeHbbs,
        relay_address: std::net::SocketAddr,
    }

    fn world<R, F>(signed: bool, serve: F) -> (World, thread::JoinHandle<R>)
    where
        R: Send + 'static,
        F: FnOnce(PeerIo, ed25519_dalek::SigningKey) -> R + Send + 'static,
    {
        let server_key = new_signing_key();
        let identity = new_signing_key();
        let identity_for_peer = identity.clone();
        let (relay_address, relay) = spawn_relay(move |io, _seen| serve(io, identity_for_peer));
        let signed_pk = if signed { server_signed_pk(&server_key, PEER, &identity) } else { Vec::new() };
        let relay_text = relay_address.to_string();
        let hbbs = FakeHbbs::start(move |_: ConnType| HbbsAnswer::Relay {
            relay_server: relay_text.clone(),
            uuid: "lab-ticket".to_string(),
            signed_pk: signed_pk.clone(),
        });
        (World { server_key, hbbs, relay_address }, relay)
    }

    fn config_for(world: &World) -> LabConfig {
        let mut map: HashMap<&'static str, String> = HashMap::new();
        map.insert("RD_G0_ROUTE", "relay".to_string());
        map.insert("RD_G0_SERVER", format!("127.0.0.1:{}", world.hbbs.address.port()));
        map.insert("RD_G0_RELAY_PORT", world.relay_address.port().to_string());
        map.insert("RD_G0_KEY", public_key_base64(&world.server_key));
        map.insert("RD_G0_PEER", PEER.to_string());
        map.insert("RD_G0_PASSWORD", PASSWORD.to_string());
        map.insert("RD_G0_NOTE", NOTE.to_string());
        map.insert("RD_G0_BANNER_TIMEOUT_MS", "5000".to_string());
        LabConfig::from_lookup(&lookup(map)).expect("config")
    }

    #[test]
    fn configuration_parses_validates_and_reports_what_is_missing() {
        let mut map: HashMap<&'static str, String> = HashMap::new();
        assert!(LabConfig::from_lookup(&lookup(map.clone())).is_err(), "a relay run needs a server");
        map.insert("RD_G0_SERVER", "hbbs.example:21116".to_string());
        assert!(LabConfig::from_lookup(&lookup(map.clone())).is_err(), "and a peer id");
        map.insert("RD_G0_PEER", "123".to_string());
        let ok = LabConfig::from_lookup(&lookup(map.clone())).expect("minimal relay config");
        assert_eq!((ok.server.as_str(), ok.server_port, ok.relay_port), ("hbbs.example", 21116, 21117));
        assert_eq!((ok.target_host.as_str(), ok.target_port), ("127.0.0.1", 22));
        assert!(!ok.plain_ack && !ok.request_approval);
        let mut direct = HashMap::new();
        direct.insert("RD_G0_ROUTE", "direct".to_string());
        direct.insert("RD_G0_DIRECT", "[::1]:21118".to_string());
        let direct = LabConfig::from_lookup(&lookup(direct)).expect("direct config needs no peer id");
        assert_eq!((direct.direct_host.as_str(), direct.direct_port), ("::1", 21118));
        let mut ws = HashMap::new();
        ws.insert("RD_G0_SERVER", "wss://hbbs.example:443/ws/id".to_string());
        ws.insert("RD_G0_PEER", "123".to_string());
        let ws = LabConfig::from_lookup(&lookup(ws)).expect("a WebSocket rendezvous endpoint is taken whole");
        assert_eq!(ws.server, "wss://hbbs.example:443/ws/id");
        let mut bad = HashMap::new();
        bad.insert("RD_G0_ROUTE", "carrier-pigeon".to_string());
        assert!(LabConfig::from_lookup(&lookup(bad)).is_err());
        map.insert("RD_G0_TARGET", "10.0.0.5:2222".to_string());
        map.insert("RD_G0_CONCURRENCY", "99".to_string());
        let tuned = LabConfig::from_lookup(&lookup(map)).unwrap();
        assert_eq!((tuned.target_host.as_str(), tuned.target_port, tuned.concurrency), ("10.0.0.5", 2222, 12));
    }

    #[test]
    fn the_port_forward_stub_runs_start_to_finish_against_the_fake_device() {
        let (world, device) = world(true, |mut io, identity| {
            io.key_exchange(PEER, &identity).unwrap();
            io.send(&hash_message("s", "c"));
            let login = io.recv_login();
            assert_eq!(login.get_password(), &expected_password_hash(PASSWORD, "s", "c")[..]);
            assert_eq!(login.get_port_forward().get_host(), "127.0.0.1");
            io.send(&login_ok_message("Linux", "1.5.1", false));
            fake_ssh(&mut io, true, &host_key_blob());
            io.assert_client_closes(Duration::from_secs(5));
        });
        let config = config_for(&world);
        let report = run_port_forward_lab(&config);
        device.join().unwrap();
        assert!(report.failed().is_empty(), "{}", report.to_json());
        assert_eq!(report.verdict_of("G0-2.login"), Some(&Verdict::Pass));
        assert_eq!(report.verdict_of("G0-2.banner"), Some(&Verdict::Pass));
        assert_eq!(report.verdict_of("G0-2.host_key"), Some(&Verdict::Pass));
        assert_eq!(report.verdict_of("G0-2.libssh2_host_key_flow"), Some(&Verdict::Open));
        let json = report.to_json();
        assert!(json.contains("\"ssh_host_key_type\":\"ssh-ed25519\""), "{json}");
        assert!(json.contains("\"ssh_banner\":\"SSH-2.0-FakeSshd_1.0\""), "{json}");
        assert!(json.contains(&format!("\"ssh_host_key_tag\":\"{}\"", key_tag(&host_key_blob()))));
    }

    #[test]
    fn the_port_forward_stub_reports_a_dead_target_as_a_failed_check_with_the_code() {
        let (world, device) = world(true, |mut io, identity| {
            io.key_exchange(PEER, &identity).unwrap();
            io.send(&hash_message("s", "c"));
            let _ = io.recv_login();
            io.send(&login_error_message("Failed to access remote 127.0.0.1:22, please make sure if it is open"));
        });
        let report = run_port_forward_lab(&config_for(&world));
        device.join().unwrap();
        assert_eq!(report.failed(), vec!["G0-2.login"]);
        let json = report.to_json();
        assert!(json.contains("target_unreachable"), "{json}");
    }

    #[test]
    fn the_port_forward_stub_notices_silence_and_a_non_ssh_port() {
        let (world, device) = world(true, |mut io, identity| {
            io.key_exchange(PEER, &identity).unwrap();
            io.send(&hash_message("s", "c"));
            let _ = io.recv_login();
            io.send(&login_ok_message("Linux", "1.5.1", false));
            io.send_raw(b"HTTP/1.1 400 Bad Request\r\n\r\n");
            io.assert_client_closes(Duration::from_secs(6));
        });
        let mut config = config_for(&world);
        config.banner_timeout = Duration::from_millis(700);
        let report = run_port_forward_lab(&config);
        device.join().unwrap();
        assert_eq!(report.verdict_of("G0-2.banner"), Some(&Verdict::Fail));
    }

    #[test]
    fn evidence_never_contains_a_secret_an_address_or_a_whole_fingerprint() {
        let (world, device) = world(true, |mut io, identity| {
            io.key_exchange(PEER, &identity).unwrap();
            io.send(&hash_message("s", "c"));
            let _ = io.recv_login();
            io.send(&login_ok_message("Linux", "1.5.1", false));
            fake_ssh(&mut io, false, &host_key_blob());
            io.assert_client_closes(Duration::from_secs(5));
        });
        // (A token would switch the rendezvous to its secure mode, which the fake server does not speak.)
        let config = config_for(&world);
        let report = run_port_forward_lab(&config);
        device.join().unwrap();
        let json = report.to_json();
        for secret in [PASSWORD, PEER, "127.0.0.1", &world.hbbs.address.port().to_string(),
            &public_key_base64(&world.server_key)] {
            assert!(!json.contains(secret), "evidence leaks {secret:?}: {json}");
        }
        assert!(json.contains(NOTE), "the note is the user's own text and is kept");
        // Only a 6-hex-digit tag stands for the identity key.
        let tag_start = json.find("\"identity_key_tag\":\"").expect("tag") + "\"identity_key_tag\":\"".len();
        assert_eq!(json[tag_start..].find('"'), Some(6));
        assert!(json.starts_with("{\"schema\":\"rustdesk-g0-lab/1\""));
    }

    // ---- a fake terminal service ----

    fn fake_terminal(io: &mut PeerIo, compress_big_output: bool) -> u32 {
        let mut resized = 0u32;
        loop {
            let message = match io.recv_within(Duration::from_secs(8)) {
                Ok(Some(message)) => message,
                _ => return resized,
            };
            let Some(Message_oneof_union::terminal_action(action)) = message.union else { continue };
            let mut response = TerminalResponse::new();
            use crate::protocol::message_proto::TerminalAction_oneof_union as A;
            match action.union {
                Some(A::open(_)) => {
                    let mut opened = TerminalOpened::new();
                    opened.set_success(true);
                    opened.set_pid(4242);
                    response.set_opened(opened);
                }
                Some(A::data(input)) => {
                    assert!(!input.get_compressed(), "input is never compressed");
                    let text = String::from_utf8_lossy(input.get_data()).to_string();
                    let output = if text.contains("RDLAB_$((6*7))") || text.contains("RDLAB_$(6*7)") || text.contains("!x!") {
                        "RDLAB_42\r\n".to_string()
                    } else if text.contains("RDLAB_BURST") {
                        let mut big = String::new();
                        for i in 0..=400 {
                            big.push_str(&format!("RDLAB_BURST_{i}_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\r\n"));
                        }
                        big.push_str("RDLAB_DONE_2\r\n");
                        big
                    } else if text.contains("RDLAB_AFTER_RESIZE") {
                        "RDLAB_AFTER_RESIZE\r\n".to_string()
                    } else {
                        let mut error = crate::protocol::message_proto::TerminalError::new();
                        error.set_message("command not found".to_string());
                        let mut r = TerminalResponse::new();
                        r.set_error(error);
                        let mut m = Message::new();
                        m.set_terminal_response(r);
                        io.send(&m);
                        continue;
                    };
                    let mut data = TerminalData::new();
                    if compress_big_output && output.len() > 1000 {
                        data.set_data(zstd::bulk::compress(output.as_bytes(), 3).unwrap());
                        data.set_compressed(true);
                    } else {
                        data.set_data(output.into_bytes());
                    }
                    response.set_data(data);
                }
                Some(A::resize(_)) => {
                    resized += 1;
                    continue;
                }
                Some(A::close(_)) => {
                    let mut closed = TerminalClosed::new();
                    closed.set_exit_code(0);
                    response.set_closed(closed);
                    let mut m = Message::new();
                    m.set_terminal_response(response);
                    io.send(&m);
                    return resized;
                }
                None => continue,
            }
            let mut m = Message::new();
            m.set_terminal_response(response);
            io.send(&m);
        }
    }

    /// Two sessions on a fake device; `second_identity_differs` makes the second
    /// connection present another identity key (signed by the same server).
    fn run_two_terminal_sessions(second_identity_differs: bool, platform: &'static str, shell: &str) -> (Report, String) {
        let server_key = new_signing_key();
        let first = new_signing_key();
        let second = if second_identity_differs { new_signing_key() } else { first.clone() };
        let identities = [first, second];
        let mut relays = Vec::new();
        let mut relay_addresses = Vec::new();
        let mut signed_pks = Vec::new();
        for identity in &identities {
            let identity = identity.clone();
            signed_pks.push(server_signed_pk(&server_key, PEER, &identity));
            let (address, handle) = spawn_relay(move |mut io, _seen| {
                io.key_exchange(PEER, &identity).unwrap();
                io.send(&hash_message("s", "c"));
                let login = io.recv_login();
                assert!(login.has_terminal());
                io.send(&login_ok_message(platform, "1.5.1", true));
                fake_terminal(&mut io, true)
            });
            relay_addresses.push(address);
            relays.push(handle);
        }
        let addresses: Vec<String> = relay_addresses.iter().map(|a| a.to_string()).collect();
        let counter = std::sync::atomic::AtomicUsize::new(0);
        let hbbs = FakeHbbs::start(move |_: ConnType| {
            let index = counter.fetch_add(1, std::sync::atomic::Ordering::SeqCst).min(1);
            HbbsAnswer::Relay {
                relay_server: addresses[index].clone(),
                uuid: "lab-ticket".to_string(),
                signed_pk: signed_pks[index].clone(),
            }
        });
        let mut map: HashMap<&'static str, String> = HashMap::new();
        map.insert("RD_G0_SERVER", format!("127.0.0.1:{}", hbbs.address.port()));
        map.insert("RD_G0_KEY", public_key_base64(&server_key));
        map.insert("RD_G0_PEER", PEER.to_string());
        map.insert("RD_G0_PASSWORD", PASSWORD.to_string());
        map.insert("RD_G0_SHELL", shell.to_string());
        let config = LabConfig::from_lookup(&lookup(map)).unwrap();
        let report = run_terminal_lab(&config);
        for relay in relays {
            relay.join().unwrap();
        }
        let json = report.to_json();
        (report, json)
    }

    #[test]
    fn the_terminal_stub_runs_open_io_zstd_resize_error_close_and_compares_identities() {
        let (report, json) = run_two_terminal_sessions(false, "Linux", "");
        assert!(report.failed().is_empty(), "{json}");
        for id in ["first", "second"] {
            for step in ["gate", "open", "io", "zstd", "resize", "close"] {
                assert_eq!(report.verdict_of(&format!("G0-3.{id}.{step}")), Some(&Verdict::Pass), "{id}.{step}: {json}");
            }
        }
        assert_eq!(report.verdict_of("G0-3.identity_stable"), Some(&Verdict::Pass));
        assert_eq!(report.verdict_of("G0-3.session_id_reconnect"), Some(&Verdict::Open));
        assert!(json.contains("\"signed_pk_usable\":true"));
        assert!(json.contains("\"identity_key_stable_between_connections\":true"));
        assert!(json.contains("\"zstd_seen_in_burst\":true"));
        assert!(json.contains("\"first_terminal_error_text\":\"command not found\""));
        assert!(json.contains("\"closed_exit_code\":0"));
        for secret in [PASSWORD, PEER] {
            assert!(!json.contains(secret), "evidence leaks {secret:?}");
        }
    }

    #[test]
    fn the_shell_syntax_follows_the_devices_platform_unless_overridden() {
        assert_eq!(ShellKind::choose("", "Windows"), ShellKind::PowerShell);
        assert_eq!(ShellKind::choose("", "Mac OS"), ShellKind::Posix);
        assert_eq!(ShellKind::choose("", "Linux"), ShellKind::Posix);
        assert_eq!(ShellKind::choose("", ""), ShellKind::Posix);
        assert_eq!(ShellKind::choose("cmd", "Linux"), ShellKind::Cmd);
        assert_eq!(ShellKind::choose("posix", "Windows"), ShellKind::Posix);
        // The marker is computed by the shell: the typed text must not contain it.
        for kind in [ShellKind::Posix, ShellKind::PowerShell, ShellKind::Cmd] {
            assert!(!contains(kind.marker_command(), b"RDLAB_42"), "{kind:?}");
            assert!(kind.marker_command().ends_with(b"\r"), "{kind:?}");
        }
        let mut bad = HashMap::new();
        bad.insert("RD_G0_SERVER", "h:1".to_string());
        bad.insert("RD_G0_PEER", "1".to_string());
        bad.insert("RD_G0_SHELL", "fish".to_string());
        assert!(LabConfig::from_lookup(&lookup(bad)).is_err());
    }

    #[test]
    fn the_terminal_stub_types_powershell_commands_for_a_windows_device() {
        let (report, json) = run_two_terminal_sessions(false, "Windows", "");
        assert!(report.failed().is_empty(), "{json}");
        assert!(json.contains("\"shell_kind\":\"PowerShell\""), "{json}");
        assert_eq!(report.verdict_of("G0-3.first.io"), Some(&Verdict::Pass));
    }

    #[test]
    fn the_terminal_stub_flags_an_identity_key_that_changes_between_connections() {
        let (report, json) = run_two_terminal_sessions(true, "Linux", "");
        assert_eq!(report.verdict_of("G0-3.identity_stable"), Some(&Verdict::Fail), "{json}");
        assert!(json.contains("\"identity_key_stable_between_connections\":false"), "{json}");
    }

    #[test]
    fn the_terminal_stub_records_an_unsigned_server_as_the_statistic_the_plan_wants() {
        let (world, _device) = world(false, |_io, _identity| ());
        let config = config_for(&world);
        let report = run_terminal_lab(&config);
        let json = report.to_json();
        assert_eq!(report.verdict_of("G0-3.first.login"), Some(&Verdict::Fail));
        assert!(json.contains("\"signed_pk_usable\":false"), "{json}");
        assert!(json.contains("\"gate_reason\":\"unsigned\""), "{json}");
        assert!(json.contains("requires_verified_channel"), "{json}");
    }

    #[test]
    fn a_device_without_terminal_support_fails_the_open_check_with_the_reason() {
        let (world, device) = world(true, |mut io, identity| {
            io.key_exchange(PEER, &identity).unwrap();
            io.send(&hash_message("s", "c"));
            let _ = io.recv_login();
            io.send(&login_ok_message("Android", "1.4.8", false));
            io.assert_client_closes(Duration::from_secs(3));
        });
        let report = run_terminal_lab(&config_for(&world));
        device.join().unwrap();
        assert_eq!(report.verdict_of("G0-3.first.open"), Some(&Verdict::Fail));
        assert!(report.to_json().contains("\"features_terminal\":false"));
    }

    #[test]
    fn bounded_zstd_refuses_oversized_and_damaged_input() {
        let big = vec![b'a'; TERMINAL_OUTPUT_LIMIT + 1024];
        let compressed = zstd::bulk::compress(&big, 3).unwrap();
        assert!(compressed.len() < 4096, "a decompression bomb");
        assert!(bounded_zstd(&compressed).is_err());
        assert_eq!(bounded_zstd(&zstd::bulk::compress(b"hello", 3).unwrap()).unwrap(), b"hello");
        assert!(bounded_zstd(b"not zstd at all").is_err());
    }

    #[test]
    fn the_real_device_tests_are_ignored_and_say_how_to_run_them() {
        // The two lab entry points must stay opt-in: a plain `cargo test` never reaches a network.
        let source = include_str!("g0_lab.rs");
        for name in ["g0_2_port_forward_against_a_real_device", "g0_3_terminal_against_a_real_device"] {
            let at = source.find(&format!("fn {name}")).expect(name);
            let before = &source[..at];
            let attribute = before.rfind("#[ignore").expect("ignore attribute");
            assert!(before[attribute..].contains("runbook"), "{name} points at the runbook");
            assert!(at - attribute < 220, "the ignore attribute belongs to {name}");
        }
    }
}
