//! Wireless display: use a phone or tablet as an extra monitor of this computer.
//!
//! Roles:
//! - The computer ("desktop") shows a short one-time link code, announces itself on the LAN and
//!   lists phones that are waiting to become a display. Its server process listens on
//!   [`LISTEN_PORT`] for LAN connections that may only log in with the link code, and creates a
//!   virtual monitor for every such session.
//! - The phone ("receiver") announces itself, lists computers, receives invitations and then
//!   connects to the computer as an ordinary client with the link code as password. On the LAN it
//!   dials the computer's address directly; otherwise it falls back to the usual ID connection
//!   (P2P first, relay last).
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
/// "Y" while this computer accepts wireless display sessions.
pub const OPTION_ENABLED: &str = "wireless-display-enabled";
/// `<code>|<unix expiry seconds>`; written by the UI, consumed by the server process.
pub const OPTION_CODE: &str = "wireless-display-code";
const MAGIC: &[u8] = b"RDWD1";
const CODE_TTL_SECS: u64 = 10 * 60;
const PROBE_INTERVAL: Duration = Duration::from_secs(2);
const PEER_EXPIRY: Duration = Duration::from_secs(8);
const MAX_LISTENER_FAILURES: u32 = 5;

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
    Invite { desktop: DesktopInfo },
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
// Link code
// ---------------------------------------------------------------------------------------------

fn parse_code(value: &str) -> Option<(String, u64)> {
    let (code, expiry) = value.split_once('|')?;
    let expiry = expiry.parse().ok()?;
    if code.is_empty() {
        return None;
    }
    Some((code.to_owned(), expiry))
}

fn new_code() -> String {
    format!("{:06}", rand::thread_rng().gen_range(0..1_000_000u32))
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

    /// Returns the current code and its remaining seconds, issuing a new one when needed.
    pub fn ensure_code() -> (String, u64) {
        let now = now_secs();
        if let Some((code, expiry)) = parse_code(&get_option(OPTION_CODE)) {
            if expiry > now + 5 {
                return (code, expiry - now);
            }
        }
        refresh_code()
    }

    pub fn refresh_code() -> (String, u64) {
        let code = new_code();
        set_option(
            OPTION_CODE.to_owned(),
            format!("{}|{}", code, now_secs() + CODE_TTL_SECS),
        );
        (code, CODE_TTL_SECS)
    }

    pub fn is_enabled() -> bool {
        get_option(OPTION_ENABLED) == "Y" && super::desktop_unavailable().is_empty()
    }

    pub fn set_enabled(on: bool) {
        set_option(
            OPTION_ENABLED.to_owned(),
            if on { "Y".to_owned() } else { "".to_owned() },
        );
        if !on {
            set_option(OPTION_CODE.to_owned(), "".to_owned());
            stop();
        }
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
                _ => {}
            }
        }
        log::info!("wireless display: desktop discovery stopped");
    }

    fn remember_phone(phone: PhoneInfo, addr: SocketAddr) {
        let key = if phone.id.is_empty() {
            addr.ip().to_string()
        } else {
            phone.id.clone()
        };
        STATE.lock().unwrap().phones.insert(
            key,
            Seen {
                info: phone,
                addr,
                at: Instant::now(),
            },
        );
    }

    /// Asks a discovered phone to show the link code prompt for this computer.
    pub fn invite(phone_key: &str) -> ResultType<()> {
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
        let packet = Packet::Invite {
            desktop: current_info(),
        };
        socket.send_to(&encode(&packet), addr)?;
        Ok(())
    }

    /// JSON snapshot for the UI.
    pub fn poll() -> String {
        let enabled = is_enabled();
        let (code, expires_in) = if enabled {
            ensure_code()
        } else {
            (String::new(), 0)
        };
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
                })
            })
            .collect();
        phones.sort_by(|a, b| a["name"].as_str().cmp(&b["name"].as_str()));
        serde_json::json!({
            "enabled": enabled,
            "unavailable": super::desktop_unavailable(),
            "running": state.worker.is_some(),
            "code": code,
            "expires_in": expires_in,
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
        me: PhoneInfo,
        desktops: HashMap<String, Seen<DesktopInfo>>,
        invite: Option<DesktopInfo>,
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
        let socket = bind_discovery_socket()?;
        let stop = Arc::new(AtomicBool::new(false));
        state.worker = Some(Worker { stop: stop.clone() });
        std::thread::spawn(move || run(socket, stop));
        log::info!("wireless display: receiver started");
        Ok(())
    }

    pub fn stop() {
        let mut state = STATE.lock().unwrap();
        state.worker = None;
        state.desktops.clear();
        state.invite = None;
    }

    fn me() -> PhoneInfo {
        STATE.lock().unwrap().me.clone()
    }

    fn run(socket: UdpSocket, stop: Arc<AtomicBool>) {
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
                    remember_desktop(desktop, addr, false);
                }
                Some(Packet::DesktopHere { desktop }) => remember_desktop(desktop, addr, false),
                Some(Packet::Invite { desktop }) => remember_desktop(desktop, addr, true),
                _ => {}
            }
        }
        log::info!("wireless display: receiver stopped");
    }

    fn remember_desktop(mut desktop: DesktopInfo, addr: SocketAddr, invited: bool) {
        if desktop.id.is_empty() {
            return;
        }
        // The address the packet came from is reachable for sure; try it first.
        let from = addr.ip().to_string();
        desktop.addrs.retain(|a| a != &from);
        desktop.addrs.insert(0, from);
        let mut state = STATE.lock().unwrap();
        if invited {
            state.invite = Some(desktop.clone());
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

    /// JSON snapshot for the UI; a pending invitation is returned once.
    pub fn poll() -> String {
        let mut state = STATE.lock().unwrap();
        prune(&mut state.desktops);
        let mut desktops: Vec<_> = state.desktops.values().map(|s| s.info.clone()).collect();
        desktops.sort_by(|a, b| a.name.cmp(&b.name));
        serde_json::json!({
            "running": state.worker.is_some(),
            "desktops": desktops,
            "invite": state.invite.take(),
        })
        .to_string()
    }

    /// Prepares the connection to `desktop_id`: if it was seen on the LAN, the client dials it
    /// directly before trying the rendezvous server.
    pub fn prepare_connect(desktop_id: &str) {
        let state = STATE.lock().unwrap();
        match state.desktops.get(desktop_id) {
            Some(seen) => set_lan_target(&seen.info),
            None => clear_lan_target(desktop_id),
        }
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
// Server process (desktop): code check, LAN listener, virtual monitors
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

    #[derive(Default)]
    struct CodeState {
        used: Vec<String>,
        listener_failures: u32,
    }

    lazy_static::lazy_static! {
        static ref CODE: Mutex<CodeState> = Default::default();
    }

    fn is_enabled() -> bool {
        Config::get_option(OPTION_ENABLED) == "Y" && super::desktop_unavailable().is_empty()
    }

    fn active_code(state: &CodeState) -> Option<String> {
        if !is_enabled() {
            return None;
        }
        let (code, expiry) = parse_code(&Config::get_option(OPTION_CODE))?;
        if expiry <= now_secs() || state.used.contains(&code) {
            return None;
        }
        Some(code)
    }

    fn retire(state: &mut CodeState, code: String) {
        state.used.push(code);
        // Codes are random; a short history is enough to stop a stale UI from reviving one.
        if state.used.len() > 16 {
            state.used.remove(0);
        }
        state.listener_failures = 0;
        Config::set_option(OPTION_CODE.to_owned(), "".to_owned());
    }

    /// Consumes the link code if `matches` accepts it. One code admits one session.
    pub fn take_code_if(matches: impl Fn(&str) -> bool) -> bool {
        let mut state = CODE.lock().unwrap();
        let Some(code) = active_code(&state) else {
            return false;
        };
        if !matches(&code) {
            return false;
        }
        retire(&mut state, code);
        true
    }

    /// A wrong code on the wireless listener; the code is burned after a few attempts.
    pub fn record_listener_failure() {
        let mut state = CODE.lock().unwrap();
        let Some(code) = active_code(&state) else {
            return;
        };
        state.listener_failures += 1;
        if state.listener_failures >= MAX_LISTENER_FAILURES {
            log::warn!("wireless display: too many wrong link codes, code retired");
            retire(&mut state, code);
        }
    }

    /// Accepts LAN connections from phones while wireless display is enabled. Only link code
    /// logins are allowed on them (see `ConnectionMeta::wireless_display`).
    pub async fn listen(server: ServerPtr) {
        let mut listener: Option<hbb_common::tokio::net::TcpListener> = None;
        loop {
            let enabled = is_enabled()
                && !option2bool("stop-service", &Config::get_option("stop-service"));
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

    /// Creates the virtual monitor for a connection; returns its display name.
    #[cfg(target_os = "macos")]
    pub fn plug_in(conn_id: i32, width: u32, height: u32) -> ResultType<DisplayGuard> {
        let serial = 0x5744_0000 | (conn_id as u32 & 0xffff);
        let display_id = crate::platform::macos::create_virtual_display(
            width,
            height,
            hidpi_for(width, height),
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
    pub fn plug_in(conn_id: i32, _width: u32, _height: u32) -> ResultType<DisplayGuard> {
        let name = crate::virtual_display_manager::amyuni_idd::plug_in_wireless_monitor()?;
        log::info!("wireless display: created display {} for conn {}", name, conn_id);
        Ok(DisplayGuard { name })
    }

    #[cfg(not(any(target_os = "macos", windows)))]
    pub fn plug_in(_conn_id: i32, _width: u32, _height: u32) -> ResultType<DisplayGuard> {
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
        "desktop-set-enabled" => {
            let on = arg == "Y";
            if on && !desktop_unavailable().is_empty() {
                Err(hbb_common::anyhow::anyhow!("{}", desktop_unavailable()))
            } else if on {
                desktop::start().map(|_| {
                    desktop::set_enabled(true);
                    desktop::poll()
                })
            } else {
                desktop::set_enabled(false);
                Ok(desktop::poll())
            }
        }
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-start" => {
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
        "desktop-poll" => Ok(desktop::poll()),
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-refresh-code" => {
            desktop::refresh_code();
            Ok(desktop::poll())
        }
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        "desktop-invite" => desktop::invite(arg).map(|_| String::new()),
        "receiver-start" => receiver::start(arg).map(|_| receiver::poll()),
        "receiver-stop" => {
            receiver::stop();
            Ok(String::new())
        }
        "receiver-poll" => Ok(receiver::poll()),
        "receiver-prepare" => {
            receiver::prepare_connect(arg);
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
        };
        let bytes = encode(&p);
        assert!(bytes.starts_with(MAGIC));
        assert_eq!(decode(&bytes), Some(p));
        assert_eq!(decode(b"garbage"), None);
        assert_eq!(decode(b"RDWD1{not json"), None);
    }

    #[test]
    fn code_format() {
        for _ in 0..100 {
            let c = new_code();
            assert_eq!(c.len(), 6);
            assert!(c.chars().all(|ch| ch.is_ascii_digit()));
        }
        assert_eq!(parse_code("012345|99"), Some(("012345".into(), 99)));
        assert_eq!(parse_code("|99"), None);
        assert_eq!(parse_code("012345"), None);
        assert_eq!(parse_code("012345|x"), None);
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
