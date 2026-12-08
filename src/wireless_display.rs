//! Wireless display: use a phone or tablet as an extra monitor of this computer.
//!
//! Discover on LAN or USB networking, or issue an invitation for an ID session.
//!
//! Roles:
//! - The computer ("desktop") announces itself on the LAN and lists phones waiting to become a
//!   display. Selecting a phone on the computer makes it issue a one-time
//!   token and send it to that phone in an invitation. Its server process listens on
//!   [`LISTEN_PORT`] for LAN connections, which may only log in with such a token, and creates a
//!   virtual monitor for every session.
//! - The phone ("receiver") announces itself, lists computers, and on an invitation connects
//!   straight to the computer's LAN address with the token as password.
//!
//! A phone can request discovery, but its invitation is issued by the desktop user.
//!
//! Discovery packets are `MAGIC` followed by JSON and travel over UDP [`DISCOVERY_PORT`].
// Phones compile only the receiver role; the computer-side helpers are unused there.
#![cfg_attr(any(target_os = "android", target_os = "ios"), allow(dead_code))]

use hbb_common::{
    config::{Config, RENDEZVOUS_PORT},
    log,
    rand::{self, Rng},
    ResultType,
};
use serde_derive::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

pub const DISCOVERY_PORT: u16 = (RENDEZVOUS_PORT + 4) as u16;
pub const LISTEN_PORT: u16 = (RENDEZVOUS_PORT + 5) as u16;
/// `<token>|<unix expiry>` entries joined by `;`. Written by the UI process when it invites a
/// phone, consumed by the server process when that phone logs in.
pub const OPTION_TOKENS: &str = "wireless-display-tokens";
const OPTION_ID_TOKENS: &str = "wireless-display-id-tokens";
const MAGIC: &[u8] = b"RDWD1";
const TOKEN_TTL_SECS: u64 = 60;
const MAX_TOKENS: usize = 4;
const PROBE_INTERVAL: Duration = Duration::from_secs(2);
const PEER_EXPIRY: Duration = Duration::from_secs(8);

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct DesktopInfo {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub addrs: Vec<String>,
    pub port: u16,
    /// Base64 of the computer's signing public key, used to encrypt the LAN connection.
    pub pk: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct PhoneInfo {
    #[serde(default)]
    pub id: String,
    pub name: String,
    pub width: u32,
    pub height: u32,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "t", rename_all = "snake_case")]
enum Packet {
    DesktopProbe { desktop: DesktopInfo },
    DesktopHere { desktop: DesktopInfo },
    PhoneProbe { phone: PhoneInfo },
    PhoneHere { phone: PhoneInfo },
    /// Phone asks a computer to invite it.
    ConnectRequest { phone: PhoneInfo },
    /// Computer tells a phone to connect now, with a one-time token as password.
    Invite { desktop: DesktopInfo, token: String },
}

fn encode(packet: &Packet) -> Vec<u8> {
    let mut out = MAGIC.to_vec();
    // Serializing these plain structs cannot fail.
    out.extend(serde_json::to_vec(packet).unwrap_or_default());
    out
}

fn decode(buf: &[u8]) -> Option<Packet> {
    serde_json::from_slice(buf.strip_prefix(MAGIC)?).ok()
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Private IPv4 addresses of this machine, the ones a phone on the same LAN can dial.
fn local_ipv4s() -> Vec<Ipv4Addr> {
    let mut v = Vec::new();
    #[cfg(not(target_os = "ios"))]
    for interface in default_net::get_interfaces() {
        for ipv4 in &interface.ipv4 {
            let ip = ipv4.addr;
            if ip.is_private() && !ip.is_loopback() && !v.contains(&ip) {
                v.push(ip);
            }
        }
    }
    v
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn usb_network_address(peer: IpAddr) -> Option<Ipv4Addr> {
    #[cfg(windows)]
    if let IpAddr::V4(peer) = peer {
        for interface in default_net::get_interfaces() {
            let description = interface.description.unwrap_or_default().to_ascii_lowercase();
            if !["rndis", "remote ndis", "usb ethernet"]
                .iter()
                .any(|name| description.contains(name))
            {
                continue;
            }
            for address in interface.ipv4 {
                let mask = u32::from(address.netmask);
                if u32::from(address.addr) & mask == u32::from(peer) & mask {
                    return Some(address.addr);
                }
            }
        }
    }
    #[cfg(not(windows))]
    let _ = peer;
    None
}

fn broadcast_targets() -> Vec<SocketAddr> {
    let mut v = vec![SocketAddr::from((Ipv4Addr::BROADCAST, DISCOVERY_PORT))];
    #[cfg(not(target_os = "ios"))]
    for interface in default_net::get_interfaces() {
        for ipv4 in &interface.ipv4 {
            if ipv4.addr.is_private() {
                let mask = u32::from(ipv4.netmask);
                let bcast = Ipv4Addr::from(u32::from(ipv4.addr) | !mask);
                let target = SocketAddr::from((bcast, DISCOVERY_PORT));
                if !v.contains(&target) {
                    v.push(target);
                }
            }
        }
    }
    v
}

/// Binds the shared discovery port so we also hear the other side's broadcasts. When another
/// process already holds it we still work with an ephemeral port: replies to our own probes are
/// unicast back to whatever port sent them.
fn bind_discovery_socket() -> ResultType<UdpSocket> {
    let socket = UdpSocket::bind(SocketAddr::from((Ipv4Addr::UNSPECIFIED, DISCOVERY_PORT)))
        .or_else(|err| {
            log::warn!(
                "wireless display: port {} busy ({}), using an ephemeral port",
                DISCOVERY_PORT,
                err
            );
            UdpSocket::bind(SocketAddr::from((Ipv4Addr::UNSPECIFIED, 0)))
        })?;
    socket.set_broadcast(true)?;
    socket.set_read_timeout(Some(Duration::from_millis(500)))?;
    Ok(socket)
}

fn send_broadcast(socket: &UdpSocket, packet: &Packet) {
    let bytes = encode(packet);
    for target in broadcast_targets() {
        if let Err(err) = socket.send_to(&bytes, target) {
            log::debug!("wireless display: broadcast to {} failed: {}", target, err);
        }
    }
}

struct Seen<T> {
    info: T,
    addr: SocketAddr,
    at: Instant,
}

fn prune<T>(map: &mut HashMap<String, Seen<T>>) {
    map.retain(|_, v| v.at.elapsed() < PEER_EXPIRY);
}

/// A discovery loop running on its own thread until dropped.
struct Worker {
    stop: Arc<AtomicBool>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

// ---------------------------------------------------------------------------------------------
// One-time tokens
// ---------------------------------------------------------------------------------------------

/// Unexpired `(token, expiry)` entries of [`OPTION_TOKENS`].
fn parse_tokens(value: &str, now: u64) -> Vec<(String, u64)> {
    value
        .split(';')
        .filter_map(|entry| {
            let (token, expiry) = entry.split_once('|')?;
            let expiry: u64 = expiry.parse().ok()?;
            (!token.is_empty() && expiry > now).then(|| (token.to_owned(), expiry))
        })
        .collect()
}

fn format_tokens(tokens: &[(String, u64)]) -> String {
    tokens
        .iter()
        .map(|(token, expiry)| format!("{}|{}", token, expiry))
        .collect::<Vec<_>>()
        .join(";")
}

fn new_token() -> String {
    let mut rng = rand::thread_rng();
    (0..24)
        .map(|_| char::from_digit(rng.gen_range(0..16u32), 16).unwrap_or('0'))
        .collect()
}

/// Keeps the unexpired tokens of `value` plus `token`, newest last, at most [`MAX_TOKENS`].
fn add_token(value: &str, token: &str, now: u64) -> String {
    let mut tokens = parse_tokens(value, now);
    tokens.push((token.to_owned(), now + TOKEN_TTL_SECS));
    let skip = tokens.len().saturating_sub(MAX_TOKENS);
    format_tokens(&tokens[skip..])
}

/// Removes the first unexpired token accepted by `matches`; `None` when none matches.
fn take_token(value: &str, now: u64, matches: impl Fn(&str) -> bool) -> Option<String> {
    let mut tokens = parse_tokens(value, now);
    let idx = tokens.iter().position(|(token, _)| matches(token))?;
    tokens.remove(idx);
    Some(format_tokens(&tokens))
}

/// Only LAN peers may use the wireless display listener.
fn is_lan_peer(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => v4.is_private() || v4.is_link_local() || v4.is_loopback(),
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return v4.is_private() || v4.is_link_local() || v4.is_loopback();
            }
            let first = v6.segments()[0];
            v6.is_loopback() || (first & 0xfe00) == 0xfc00 || (first & 0xffc0) == 0xfe80
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Desktop side, UI process
// ---------------------------------------------------------------------------------------------

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub mod desktop {
    use super::*;
    use crate::ui_interface::{get_option, set_option};

    #[derive(Default)]
    struct State {
        worker: Option<Worker>,
        phones: HashMap<String, Seen<PhoneInfo>>,
        info: DesktopInfo,
        info_at: Option<Instant>,
        socket: Option<Arc<UdpSocket>>,
    }

    lazy_static::lazy_static! {
        static ref STATE: Mutex<State> = Default::default();
    }

    fn build_info() -> DesktopInfo {
        let pk = crate::ipc::get_config("wireless-display-public-key")
            .ok()
            .flatten()
            .unwrap_or_else(|| crate::encode64(Config::get_key_pair().1));
        DesktopInfo {
            id: crate::ui_interface::get_id(),
            name: crate::common::hostname(),
            platform: hbb_common::whoami::platform().to_string(),
            addrs: local_ipv4s().iter().map(|ip| ip.to_string()).collect(),
            port: LISTEN_PORT,
            pk,
        }
    }

    fn current_info() -> DesktopInfo {
        let mut state = STATE.lock().unwrap();
        let stale = state
            .info_at
            .map(|t| t.elapsed() > Duration::from_secs(10))
            .unwrap_or(true);
        if !stale {
            return state.info.clone();
        }
        drop(state);
        // Built without the lock: `get_id` talks to the server process over IPC.
        let info = build_info();
        state = STATE.lock().unwrap();
        state.info = info.clone();
        state.info_at = Some(Instant::now());
        info
    }

    /// Registers a fresh one-time token with the server process and returns it.
    fn issue_token(option: &str) -> String {
        let token = new_token();
        set_option(
            option.to_owned(),
            add_token(&get_option(option), &token, now_secs()),
        );
        token
    }

    fn send_invite(socket: &UdpSocket, addr: SocketAddr) -> ResultType<()> {
        let mut desktop = current_info();
        if let Some(address) = usb_network_address(addr.ip()) {
            desktop.addrs = vec![address.to_string()];
        }
        let packet = Packet::Invite {
            desktop,
            token: issue_token(OPTION_TOKENS),
        };
        socket.send_to(&encode(&packet), addr)?;
        log::info!("wireless display: invited {}", addr);
        Ok(())
    }

    pub fn is_enabled() -> bool {
        super::desktop_unavailable().is_empty()
            && !hbb_common::config::is_outgoing_only()
            && !hbb_common::config::option2bool("stop-service", &get_option("stop-service"))
    }

    pub fn issue_id_invitation() -> ResultType<String> {
        if !is_enabled() {
            hbb_common::bail!("副屏服务当前不可用");
        }
        let id = crate::ui_interface::get_id();
        if id.is_empty() {
            hbb_common::bail!("本设备 ID 尚未就绪");
        }
        Ok(serde_json::json!({
            "invitationId": id,
            "invitationCode": issue_token(OPTION_ID_TOKENS),
        }).to_string())
    }

    /// Starts announcing this computer and collecting phones. Idempotent.
    pub fn start() -> ResultType<()> {
        let mut state = STATE.lock().unwrap();
        if state.worker.is_some() {
            return Ok(());
        }
        let socket = Arc::new(bind_discovery_socket()?);
        let stop = Arc::new(AtomicBool::new(false));
        state.worker = Some(Worker { stop: stop.clone() });
        state.socket = Some(socket.clone());
        std::thread::spawn(move || run(socket, stop));
        log::info!("wireless display: desktop discovery started");
        Ok(())
    }

    pub fn stop() {
        let mut state = STATE.lock().unwrap();
        state.worker = None;
        state.socket = None;
        state.phones.clear();
    }

    fn run(socket: Arc<UdpSocket>, stop: Arc<AtomicBool>) {
        let mut last_probe: Option<Instant> = None;
        let mut buf = [0u8; 4096];
        while !stop.load(Ordering::Relaxed) {
            if last_probe.map(|t| t.elapsed() >= PROBE_INTERVAL).unwrap_or(true) {
                send_broadcast(
                    &socket,
                    &Packet::DesktopProbe {
                        desktop: current_info(),
                    },
                );
                last_probe = Some(Instant::now());
            }
            let Ok((len, addr)) = socket.recv_from(&mut buf) else {
                continue;
            };
            match decode(&buf[..len]) {
                Some(Packet::PhoneProbe { phone }) => {
                    let reply = Packet::DesktopHere {
                        desktop: current_info(),
                    };
                    if let Err(err) = socket.send_to(&encode(&reply), addr) {
                        log::debug!("wireless display: reply to {} failed: {}", addr, err);
                    }
                    remember_phone(phone, addr);
                }
                Some(Packet::PhoneHere { phone }) => remember_phone(phone, addr),
                Some(Packet::ConnectRequest { phone }) => {
                    remember_phone(phone, addr);
                }
                _ => {}
            }
        }
        log::info!("wireless display: desktop discovery stopped");
    }

    fn remember_phone(phone: PhoneInfo, addr: SocketAddr) {
        let key = addr.ip().to_string();
        STATE.lock().unwrap().phones.insert(
            key,
            Seen {
                info: phone,
                addr,
                at: Instant::now(),
            },
        );
    }

    /// Tells a discovered phone to connect now.
    pub fn connect(phone_key: &str) -> ResultType<()> {
        if !is_enabled() {
            hbb_common::bail!("副屏服务当前不可用");
        }
        let (socket, addr) = {
            let state = STATE.lock().unwrap();
            let Some(seen) = state.phones.get(phone_key) else {
                hbb_common::bail!("The phone is no longer online");
            };
            let Some(socket) = state.socket.clone() else {
                hbb_common::bail!("Wireless display is not started");
            };
            (socket, seen.addr)
        };
        send_invite(&socket, addr)
    }

    /// JSON snapshot for the UI.
    pub fn poll() -> String {
        let enabled = is_enabled();
        let info = current_info();
        let mut state = STATE.lock().unwrap();
        prune(&mut state.phones);
        let mut phones: Vec<_> = state
            .phones
            .iter()
            .map(|(key, seen)| {
                serde_json::json!({
                    "key": key,
                    "id": seen.info.id,
                    "name": seen.info.name,
                    "width": seen.info.width,
                    "height": seen.info.height,
                    "addr": seen.addr.ip().to_string(),
                    "usb": usb_network_address(seen.addr.ip()).is_some(),
                })
            })
            .collect();
        phones.sort_by(|a, b| {
            b["usb"].as_bool().cmp(&a["usb"].as_bool())
                .then_with(|| a["name"].as_str().cmp(&b["name"].as_str()))
        });
        serde_json::json!({
            "enabled": enabled,
            "unavailable": super::desktop_unavailable(),
            "running": state.worker.is_some(),
            "id": info.id,
            "name": info.name,
            "addrs": info.addrs,
            "phones": phones,
        })
        .to_string()
    }
}

// ---------------------------------------------------------------------------------------------
// Phone side
// ---------------------------------------------------------------------------------------------

pub mod receiver {
    use super::*;

    #[derive(Default)]
    struct State {
        worker: Option<Worker>,
        socket: Option<Arc<UdpSocket>>,
        me: PhoneInfo,
        desktops: HashMap<String, Seen<DesktopInfo>>,
        invite: Option<(DesktopInfo, String)>,
    }

    lazy_static::lazy_static! {
        static ref STATE: Mutex<State> = Default::default();
    }

    /// `args`: `{"name": "...", "width": 2400, "height": 1080}` (physical pixels).
    pub fn start(args: &str) -> ResultType<()> {
        let mut me: PhoneInfo = serde_json::from_str(args)?;
        me.id = Config::get_id();
        let mut state = STATE.lock().unwrap();
        state.me = me;
        if state.worker.is_some() {
            return Ok(());
        }
        let socket = Arc::new(bind_discovery_socket()?);
        let stop = Arc::new(AtomicBool::new(false));
        state.worker = Some(Worker { stop: stop.clone() });
        state.socket = Some(socket.clone());
        std::thread::spawn(move || run(socket, stop));
        log::info!("wireless display: receiver started");
        Ok(())
    }

    pub fn stop() {
        let mut state = STATE.lock().unwrap();
        state.worker = None;
        state.socket = None;
        state.desktops.clear();
        state.invite = None;
    }

    fn me() -> PhoneInfo {
        STATE.lock().unwrap().me.clone()
    }

    fn run(socket: Arc<UdpSocket>, stop: Arc<AtomicBool>) {
        let mut last_probe: Option<Instant> = None;
        let mut buf = [0u8; 4096];
        while !stop.load(Ordering::Relaxed) {
            if last_probe.map(|t| t.elapsed() >= PROBE_INTERVAL).unwrap_or(true) {
                send_broadcast(&socket, &Packet::PhoneProbe { phone: me() });
                last_probe = Some(Instant::now());
            }
            let Ok((len, addr)) = socket.recv_from(&mut buf) else {
                continue;
            };
            match decode(&buf[..len]) {
                Some(Packet::DesktopProbe { desktop }) => {
                    let reply = Packet::PhoneHere { phone: me() };
                    if let Err(err) = socket.send_to(&encode(&reply), addr) {
                        log::debug!("wireless display: reply to {} failed: {}", addr, err);
                    }
                    remember_desktop(desktop, addr, None);
                }
                Some(Packet::DesktopHere { desktop }) => remember_desktop(desktop, addr, None),
                Some(Packet::Invite { desktop, token }) => {
                    remember_desktop(desktop, addr, Some(token))
                }
                _ => {}
            }
        }
        log::info!("wireless display: receiver stopped");
    }

    fn remember_desktop(mut desktop: DesktopInfo, addr: SocketAddr, token: Option<String>) {
        if desktop.id.is_empty() {
            return;
        }
        // The address the packet came from is reachable for sure; try it first.
        let from = addr.ip().to_string();
        if token.is_some() {
            desktop.addrs = vec![from];
        } else {
            desktop.addrs.retain(|a| a != &from);
            desktop.addrs.insert(0, from);
        }
        let mut state = STATE.lock().unwrap();
        if let Some(token) = token.filter(|t| !t.is_empty()) {
            state.invite = Some((desktop.clone(), token));
        }
        state.desktops.insert(
            desktop.id.clone(),
            Seen {
                info: desktop,
                addr,
                at: Instant::now(),
            },
        );
    }

    /// JSON snapshot for the UI; a pending invitation is returned once, and the LAN
    /// connection to its computer is prepared at the same time.
    pub fn poll() -> String {
        let mut state = STATE.lock().unwrap();
        prune(&mut state.desktops);
        let mut desktops: Vec<_> = state.desktops.values().map(|s| s.info.clone()).collect();
        desktops.sort_by(|a, b| a.name.cmp(&b.name));
        let invite = state.invite.take().map(|(desktop, token)| {
            set_lan_target(&desktop);
            serde_json::json!({ "id": desktop.id, "name": desktop.name, "token": token })
        });
        serde_json::json!({
            "running": state.worker.is_some(),
            "desktops": desktops,
            "invite": invite,
        })
        .to_string()
    }

    /// Asks a discovered computer to invite this phone; the invitation arrives via [`poll`].
    pub fn request_connect(desktop_id: &str) -> ResultType<()> {
        let (socket, addr, me) = {
            let state = STATE.lock().unwrap();
            let Some(seen) = state.desktops.get(desktop_id) else {
                hbb_common::bail!("The computer is no longer online");
            };
            let Some(socket) = state.socket.clone() else {
                hbb_common::bail!("Wireless display is not started");
            };
            (socket, seen.addr, state.me.clone())
        };
        socket.send_to(&encode(&Packet::ConnectRequest { phone: me }), addr)?;
        Ok(())
    }
}

// ---------------------------------------------------------------------------------------------
// Client: LAN direct connection to a computer found by discovery
// ---------------------------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct LanTarget {
    pub addrs: Vec<SocketAddr>,
    pub pk: Vec<u8>,
}

lazy_static::lazy_static! {
    static ref LAN_TARGETS: Mutex<HashMap<String, LanTarget>> = Default::default();
}

fn set_lan_target(desktop: &DesktopInfo) {
    let pk = crate::decode64(&desktop.pk).unwrap_or_default();
    let addrs: Vec<SocketAddr> = desktop
        .addrs
        .iter()
        .filter_map(|a| a.parse::<IpAddr>().ok())
        .map(|ip| SocketAddr::new(ip, desktop.port))
        .collect();
    if addrs.is_empty() || pk.len() != hbb_common::sodiumoxide::crypto::sign::PUBLICKEYBYTES {
        clear_lan_target(&desktop.id);
        return;
    }
    LAN_TARGETS
        .lock()
        .unwrap()
        .insert(desktop.id.clone(), LanTarget { addrs, pk });
}

fn clear_lan_target(desktop_id: &str) {
    LAN_TARGETS.lock().unwrap().remove(desktop_id);
}

pub fn take_lan_target(peer_id: &str) -> Option<LanTarget> {
    LAN_TARGETS.lock().unwrap().remove(peer_id)
}

// ---------------------------------------------------------------------------------------------
// Casting this device's screen to a peer (device card "cast" button)
// ---------------------------------------------------------------------------------------------

const CAST_PENDING_TTL: Duration = Duration::from_secs(120);

lazy_static::lazy_static! {
    static ref CAST_PENDING: Mutex<HashMap<String, Instant>> = Default::default();
}

/// The bare device ID: connection targets may carry `@server` or `/r` (forced relay).
fn cast_key(peer_id: &str) -> &str {
    peer_id.split(['@', '/']).next().unwrap_or(peer_id)
}

/// Marks the next session to `peer_id` as a cast: once it is logged in, the session asks the
/// peer to connect back and show this device's screen (see `Session::cast_to_peer`).
pub fn set_cast_pending(peer_id: &str) {
    let mut pending = CAST_PENDING.lock().unwrap();
    pending.retain(|_, at| at.elapsed() < CAST_PENDING_TTL);
    pending.insert(cast_key(peer_id).to_owned(), Instant::now());
}

pub fn take_cast_pending(peer_id: &str) -> bool {
    CAST_PENDING
        .lock()
        .unwrap()
        .remove(cast_key(peer_id))
        .is_some_and(|at| at.elapsed() < CAST_PENDING_TTL)
}

// ---------------------------------------------------------------------------------------------
// Server process (desktop): token check, LAN listener, virtual monitors
// ---------------------------------------------------------------------------------------------

pub struct DisplayGuard {
    pub name: String,
    #[cfg(target_os = "macos")]
    display_id: u32,
}

#[cfg(target_os = "macos")]
impl Drop for DisplayGuard {
    fn drop(&mut self) {
        crate::platform::macos::destroy_virtual_display(self.display_id);
        log::info!("wireless display: removed display {}", self.name);
    }
}

#[cfg(windows)]
impl Drop for DisplayGuard {
    fn drop(&mut self) {
        let name = self.name.clone();
        hbb_common::tokio::task::spawn_blocking(move || {
            match crate::virtual_display_manager::amyuni_idd::plug_out_wireless_monitor() {
                Ok(()) => log::info!("wireless display: removed display {}", name),
                Err(err) => log::error!("wireless display: failed to remove {}: {}", name, err),
            }
        });
    }
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn desktop_unavailable() -> &'static str {
    #[cfg(windows)]
    {
        if !crate::virtual_display_manager::is_virtual_display_supported() {
            return "无线副屏需要 Windows 10 2004 或更新版本。";
        }
        if !crate::platform::is_installed() {
            return "请先安装 Windows MSI 后使用无线副屏。";
        }
        if !crate::platform::windows::is_self_service_running() {
            return "请启动 RUSTDESK2.0 服务后使用无线副屏。";
        }
    }
    ""
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub mod server {
    use super::*;
    use crate::server::{ConnectionMeta, ServerPtr};
    use hbb_common::config::option2bool;

    lazy_static::lazy_static! {
        // Serializes read-modify-write of the token list between concurrent logins.
        static ref TOKENS: Mutex<()> = Default::default();
    }

    fn is_enabled() -> bool {
        super::desktop_unavailable().is_empty()
            && !hbb_common::config::is_outgoing_only()
            && !option2bool("stop-service", &Config::get_option("stop-service"))
    }

    /// Consumes a one-time token if `matches` accepts one. One token admits one session.
    pub fn take_token_if(id_connection: bool, matches: impl Fn(&str) -> bool) -> bool {
        let _lock = TOKENS.lock().unwrap();
        if !is_enabled() {
            return false;
        }
        let option = if id_connection { OPTION_ID_TOKENS } else { OPTION_TOKENS };
        let Some(rest) = take_token(&Config::get_option(option), now_secs(), matches) else {
            return false;
        };
        Config::set_option(option.to_owned(), rest);
        true
    }

    /// Accepts LAN connections from phones while wireless display is enabled. Only one-time
    /// token logins are allowed on them (see `ConnectionMeta::wireless_display`).
    pub async fn listen(server: ServerPtr) {
        let mut listener: Option<hbb_common::tokio::net::TcpListener> = None;
        loop {
            let enabled = is_enabled();
            if !enabled {
                if listener.take().is_some() {
                    log::info!("wireless display: listener stopped");
                }
                hbb_common::sleep(1.).await;
                continue;
            }
            let Some(l) = listener.as_mut() else {
                match hbb_common::tcp::listen_any(LISTEN_PORT).await {
                    Ok(l) => {
                        log::info!("wireless display: listening on {:?}", l.local_addr());
                        listener = Some(l);
                    }
                    Err(err) => {
                        log::error!(
                            "wireless display: cannot listen on {}: {}",
                            LISTEN_PORT,
                            err
                        );
                        hbb_common::sleep(5.).await;
                    }
                }
                continue;
            };
            let Ok(Ok((stream, addr))) = hbb_common::timeout(1000, l.accept()).await else {
                continue;
            };
            if !is_lan_peer(addr.ip()) {
                log::warn!("wireless display: refused non-LAN connection from {}", addr);
                continue;
            }
            stream.set_nodelay(true).ok();
            log::info!("wireless display: LAN connection from {}", addr);
            let local_addr = stream
                .local_addr()
                .unwrap_or(Config::get_any_listen_addr(true));
            let server = server.clone();
            hbb_common::tokio::spawn(async move {
                let meta = ConnectionMeta {
                    wireless_display: true,
                    ..Default::default()
                };
                if let Err(err) = crate::server::create_tcp_connection(
                    server,
                    hbb_common::Stream::from(stream, local_addr),
                    addr,
                    true,
                    meta,
                )
                .await
                {
                    log::error!("wireless display: connection from {} failed: {}", addr, err);
                }
            });
        }
    }

    /// Phones report physical pixels. Large screens get a HiDPI mode so text stays readable.
    #[cfg(target_os = "macos")]
    fn hidpi_for(width: u32, height: u32) -> bool {
        width.min(height) >= 900
    }

    /// Creates the virtual monitor for a connection. `allow_hidpi` lets large phone screens
    /// use a HiDPI mode; a cast to another computer keeps 1:1 pixels.
    #[cfg(target_os = "macos")]
    pub fn plug_in(
        conn_id: i32,
        width: u32,
        height: u32,
        allow_hidpi: bool,
    ) -> ResultType<DisplayGuard> {
        let serial = 0x5744_0000 | (conn_id as u32 & 0xffff);
        let display_id = crate::platform::macos::create_virtual_display(
            width,
            height,
            allow_hidpi && hidpi_for(width, height),
            serial,
            &format!("{} Wireless Display", crate::get_app_name()),
        )?;
        log::info!(
            "wireless display: created display {} ({}x{}) for conn {}",
            display_id,
            width,
            height,
            conn_id
        );
        Ok(DisplayGuard {
            name: display_id.to_string(),
            display_id,
        })
    }

    #[cfg(windows)]
    pub fn plug_in(
        conn_id: i32,
        _width: u32,
        _height: u32,
        _allow_hidpi: bool,
    ) -> ResultType<DisplayGuard> {
        let name = crate::virtual_display_manager::amyuni_idd::plug_in_wireless_monitor()?;
        log::info!("wireless display: created display {} for conn {}", name, conn_id);
        Ok(DisplayGuard { name })
    }

    #[cfg(not(any(target_os = "macos", windows)))]
    pub fn plug_in(
        _conn_id: i32,
        _width: u32,
        _height: u32,
        _allow_hidpi: bool,
    ) -> ResultType<DisplayGuard> {
        hbb_common::bail!("Wireless display is not supported on this platform yet")
    }

    pub fn resize(display: &DisplayGuard, width: u32, height: u32) -> ResultType<()> {
        if width == 0 || height == 0 || width.max(height) > 7680 {
            hbb_common::bail!("Invalid wireless display size {}x{}", width, height);
        }
        #[cfg(target_os = "macos")]
        return crate::platform::macos::resize_virtual_display(
            display.display_id,
            width,
            height,
            hidpi_for(width, height),
        );
        #[cfg(windows)]
        {
            let mode = crate::platform::resolutions(&display.name)
                .into_iter()
                .filter(|mode| mode.width > 0 && mode.height > 0)
                .min_by_key(|mode| supported_mode_distance(
                    (mode.width as u32, mode.height as u32),
                    (width, height),
                ))
                .ok_or_else(|| hbb_common::anyhow::anyhow!("No Amyuni display modes available"))?;
            return crate::platform::change_resolution(
                &display.name,
                mode.width as usize,
                mode.height as usize,
            );
        }
        #[cfg(not(any(target_os = "macos", windows)))]
        {
            let _ = display;
            hbb_common::bail!("Wireless display is not supported on this platform yet")
        }
    }

    #[cfg(windows)]
    pub(super) fn supported_mode_distance(
        (width, height): (u32, u32),
        (target_width, target_height): (u32, u32),
    ) -> (u64, u64) {
        // Prefer the phone's aspect ratio, then the nearest size among comparable modes.
        let aspect = (u64::from(width) * u64::from(target_height))
            .abs_diff(u64::from(target_width) * u64::from(height)) * 1000 / u64::from(height);
        let size = u64::from(width.abs_diff(target_width)) + u64::from(height.abs_diff(target_height));
        (aspect, size)
    }
}

/// Entry point for Flutter (`mainGetCommon("wireless-display:<command>[:<argument>]")`).
/// Returns JSON, an empty string, or `error:<message>`.
pub fn ffi(command: &str) -> String {
    let (command, arg) = command.split_once(':').unwrap_or((command, ""));
    let result: ResultType<String> = match command {
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-id-invite" => desktop::issue_id_invitation(),
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-start" | "desktop-poll" => {
            if desktop::is_enabled() {
                desktop::start().map(|_| desktop::poll())
            } else {
                Ok(desktop::poll())
            }
        }
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-stop" => {
            desktop::stop();
            Ok(String::new())
        }
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-connect" => desktop::connect(arg).map(|_| String::new()),
        "receiver-start" => receiver::start(arg).map(|_| receiver::poll()),
        "receiver-stop" => {
            receiver::stop();
            Ok(String::new())
        }
        "receiver-poll" => Ok(receiver::poll()),
        "receiver-request" => receiver::request_connect(arg).map(|_| String::new()),
        "cast-pending" => {
            set_cast_pending(arg);
            Ok(String::new())
        }
        _ => Err(hbb_common::anyhow::anyhow!("unknown command {}", command)),
    };
    match result {
        Ok(s) => s,
        Err(err) => {
            log::error!("wireless display: {} failed: {}", command, err);
            format!("error:{}", err)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn receiver_start_accepts_screen_info_without_device_id() {
        let phone: PhoneInfo =
            serde_json::from_str(r#"{"name":"Phone","width":1920,"height":1080}"#).unwrap();
        assert!(phone.id.is_empty());
        assert_eq!(phone.name, "Phone");
        assert_eq!((phone.width, phone.height), (1920, 1080));
    }

    #[cfg(windows)]
    #[test]
    fn windows_wireless_display_prefers_matching_aspect_and_size() {
        let modes = [(1920, 1080), (3840, 2160), (2560, 1440), (1600, 1200)];
        let select = |target| {
            modes.into_iter()
                .min_by_key(|&mode| server::supported_mode_distance(mode, target))
        };
        assert_eq!(select((2560, 1440)), Some((2560, 1440)));
        assert_eq!(select((2160, 1215)), Some((1920, 1080)));
        assert_eq!(select((2048, 1536)), Some((1600, 1200)));
    }

    #[test]
    fn packet_round_trip() {
        let p = Packet::Invite {
            desktop: DesktopInfo {
                id: "123456789".into(),
                name: "mac".into(),
                platform: "Mac OS".into(),
                addrs: vec!["192.168.1.5".into()],
                port: LISTEN_PORT,
                pk: "AAAA".into(),
            },
            token: new_token(),
        };
        let bytes = encode(&p);
        assert!(bytes.starts_with(MAGIC));
        assert_eq!(decode(&bytes), Some(p));
        let request = Packet::ConnectRequest {
            phone: PhoneInfo {
                name: "Phone".into(),
                width: 2400,
                height: 1080,
                ..Default::default()
            },
        };
        assert_eq!(decode(&encode(&request)), Some(request));
        assert_eq!(decode(b"garbage"), None);
        assert_eq!(decode(b"RDWD1{not json"), None);
    }

    #[test]
    fn tokens_are_random_one_time_and_expire() {
        let a = new_token();
        assert_eq!(a.len(), 24);
        assert!(a.chars().all(|c| c.is_ascii_hexdigit()));
        assert_ne!(a, new_token());

        let now = 1_000;
        let list = add_token("", "aaa", now);
        let list = add_token(&list, "bbb", now);
        assert_eq!(
            parse_tokens(&list, now),
            vec![("aaa".into(), now + TOKEN_TTL_SECS), ("bbb".into(), now + TOKEN_TTL_SECS)]
        );
        // A matching token is consumed once; others stay.
        let rest = take_token(&list, now, |t| t == "aaa").unwrap();
        assert_eq!(parse_tokens(&rest, now).len(), 1);
        assert!(take_token(&rest, now, |t| t == "aaa").is_none());
        // Expired tokens are ignored and dropped.
        assert!(take_token(&list, now + TOKEN_TTL_SECS, |t| t == "bbb").is_none());
        assert!(parse_tokens(&add_token(&list, "ccc", now + TOKEN_TTL_SECS), now + TOKEN_TTL_SECS)
            .iter()
            .all(|(t, _)| t == "ccc"));
        // Garbage and empty entries are skipped; the list is capped.
        assert!(parse_tokens("|99;x;y|z", 0).is_empty());
        let mut many = String::new();
        for i in 0..10 {
            many = add_token(&many, &format!("t{}", i), now);
        }
        assert_eq!(parse_tokens(&many, now).len(), MAX_TOKENS);
        assert_eq!(parse_tokens(&many, now).last().unwrap().0, "t9");
    }

    #[test]
    fn cast_pending_is_taken_once() {
        set_cast_pending("wd-cast-1");
        assert!(take_cast_pending("wd-cast-1"));
        assert!(!take_cast_pending("wd-cast-1"));
        assert!(!take_cast_pending("wd-cast-2"));
        set_cast_pending("wd-cast-3/r");
        assert!(take_cast_pending("wd-cast-3@public"));
    }

    #[test]
    fn only_lan_peers_are_accepted() {
        for ip in ["192.168.1.9", "10.0.0.2", "172.16.5.1", "169.254.1.1", "127.0.0.1", "fe80::1", "fd00::1", "::ffff:192.168.1.9"] {
            assert!(is_lan_peer(ip.parse().unwrap()), "{}", ip);
        }
        for ip in ["8.8.8.8", "115.231.35.105", "2001:4860::8888", "::ffff:8.8.8.8"] {
            assert!(!is_lan_peer(ip.parse().unwrap()), "{}", ip);
        }
    }

    #[test]
    fn lan_target_requires_valid_pk() {
        let mut d = DesktopInfo {
            id: "wd-test-1".into(),
            addrs: vec!["192.168.1.5".into(), "bad".into()],
            port: LISTEN_PORT,
            pk: crate::encode64([7u8; 32]),
            ..Default::default()
        };
        set_lan_target(&d);
        let t = take_lan_target("wd-test-1").unwrap();
        assert_eq!(t.addrs, vec!["192.168.1.5:21121".parse().unwrap()]);
        assert!(take_lan_target("wd-test-1").is_none());
        d.pk = crate::encode64([7u8; 5]);
        set_lan_target(&d);
        assert!(take_lan_target("wd-test-1").is_none());
    }
}
