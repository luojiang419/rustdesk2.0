#[cfg(not(target_os = "ios"))]
use hbb_common::whoami;
use hbb_common::{
    allow_err,
    anyhow::bail,
    config::Config,
    config::{self, RENDEZVOUS_PORT},
    log,
    protobuf::Message as _,
    rendezvous_proto::*,
    ResultType,
};

use std::{
    collections::{HashMap, HashSet},
    net::{IpAddr, Ipv4Addr, SocketAddr, ToSocketAddrs, UdpSocket},
    sync::{mpsc, Mutex, RwLock},
    time::{Duration, Instant},
};

type Message = RendezvousMessage;

type LivePeers = HashMap<String, Option<SocketAddr>>;

struct Reply {
    peer: config::DiscoveryPeer,
    endpoint: Option<SocketAddr>,
}

static DISCOVERY: Mutex<()> = Mutex::new(());
lazy_static::lazy_static! {
    static ref LIVE_PEERS: RwLock<LivePeers> = Default::default();
}

pub(super) fn live_peers() -> LivePeers {
    LIVE_PEERS.read().unwrap().clone()
}

pub(super) fn is_online(id: &str) -> bool {
    LIVE_PEERS.read().unwrap().contains_key(id)
}

#[cfg(not(target_os = "ios"))]
fn device_name() -> String {
    let name = Config::get_option("lan-device-name");
    if name.trim().is_empty() {
        crate::platform::get_active_username()
    } else {
        name
    }
}

#[cfg(not(target_os = "ios"))]
pub(super) fn start_listening() -> ResultType<()> {
    let addr = SocketAddr::from(([0, 0, 0, 0], get_broadcast_port()));
    let socket = std::net::UdpSocket::bind(addr)?;
    socket.set_read_timeout(Some(std::time::Duration::from_millis(1000)))?;
    log::info!("lan discovery listener started");
    loop {
        let mut buf = [0; 2048];
        if let Ok((len, addr)) = socket.recv_from(&mut buf) {
            if let Ok(msg_in) = Message::parse_from_bytes(&buf[0..len]) {
                match msg_in.union {
                    Some(rendezvous_message::Union::PeerDiscovery(p)) => {
                        if p.cmd == "ping"
                            && !Config::get_bool_option("stop-service")
                            && Config::get_bool_option("enable-lan-discovery")
                        {
                            let id = Config::get_id();
                            if p.id == id {
                                continue;
                            }
                            if let Some(self_addr) = get_ipaddr_by_peer(&addr) {
                                let mut msg_out = Message::new();
                                let mut hostname = crate::whoami_hostname();
                                // The default hostname is "localhost" which is a bit confusing
                                if hostname == "localhost" {
                                    hostname = "unknown".to_owned();
                                }
                                let peer = PeerDiscovery {
                                    cmd: "pong".to_owned(),
                                    mac: get_mac(&self_addr),
                                    id,
                                    hostname,
                                    username: device_name(),
                                    misc: crate::rendezvous_mediator::direct_listen_port()
                                        .to_string(),
                                    platform: whoami::platform().to_string(),
                                    ..Default::default()
                                };
                                msg_out.set_peer_discovery(peer);
                                socket.send_to(&msg_out.write_to_bytes()?, addr).ok();
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
    }
}

pub fn discover() -> ResultType<()> {
    let Ok(_scan) = DISCOVERY.try_lock() else {
        return Ok(());
    };
    let id = crate::ui_interface::get_id();
    let sockets = send_query(&id)?;
    let (found, online) = collect_peers(
        spawn_wait_responses(sockets)
            .into_iter()
            .filter(|r| r.peer.id != id),
    );
    let mut cached = config::LanPeers::load();
    if merge_scan(&mut cached.peers, found) {
        config::LanPeers::store(&cached.peers);
    }
    *LIVE_PEERS.write().unwrap() = online;
    #[cfg(feature = "flutter")]
    crate::flutter_ffi::main_load_lan_peers();
    Ok(())
}

fn collect_peers(
    responses: impl IntoIterator<Item = Reply>,
) -> (HashMap<String, config::DiscoveryPeer>, LivePeers) {
    let mut found = HashMap::<String, config::DiscoveryPeer>::new();
    let mut online = LivePeers::new();
    for Reply { peer, endpoint } in responses {
        let route = online.entry(peer.id.clone()).or_default();
        if let Some(addr) = endpoint {
            *route = Some(route.map_or(addr, |old| old.min(addr)));
        }
        if let Some(existing) = found.get_mut(&peer.id) {
            existing.ip_mac.extend(peer.ip_mac);
        } else {
            found.insert(peer.id.clone(), peer);
        }
    }

    (found, online)
}

fn merge_scan(
    cached: &mut Vec<config::DiscoveryPeer>,
    mut found: HashMap<String, config::DiscoveryPeer>,
) -> bool {
    // Keep the last name and address for favorites and history after a peer leaves.
    let mut seen = HashSet::new();
    let before = cached.len();
    cached.retain(|p| seen.insert(p.id.clone()));
    let mut changed = before != cached.len();
    for old in cached.iter_mut() {
        if let Some(peer) = found.remove(&old.id) {
            changed |= !old.online
                || old.username != peer.username
                || old.hostname != peer.hostname
                || old.platform != peer.platform
                || old.ip_mac != peer.ip_mac;
            *old = peer;
        } else {
            changed |= old.online;
            old.online = false;
        }
    }
    changed |= !found.is_empty();
    cached.extend(found.into_values());
    changed
}

pub fn send_wol(id: String) {
    let interfaces = default_net::get_interfaces();
    for peer in &config::LanPeers::load().peers {
        if peer.id == id {
            for (_, mac) in peer.ip_mac.iter() {
                if let Ok(mac_addr) = mac.parse() {
                    for interface in &interfaces {
                        for ipv4 in &interface.ipv4 {
                            // remove below mask check to avoid unexpected bug
                            // if (u32::from(ipv4.addr) & u32::from(ipv4.netmask)) == (u32::from(peer_ip) & u32::from(ipv4.netmask))
                            log::info!("Send wol to {mac_addr} of {}", ipv4.addr);
                            allow_err!(wol::send_wol(mac_addr, None, Some(IpAddr::V4(ipv4.addr))));
                        }
                    }
                }
            }
            break;
        }
    }
}

#[inline]
fn get_broadcast_port() -> u16 {
    (RENDEZVOUS_PORT + 3) as _
}

fn get_mac(_ip: &IpAddr) -> String {
    #[cfg(not(target_os = "ios"))]
    if let Ok(mac) = get_mac_by_ip(_ip) {
        mac.to_string()
    } else {
        "".to_owned()
    }
    #[cfg(target_os = "ios")]
    "".to_owned()
}

#[cfg(not(target_os = "ios"))]
fn get_mac_by_ip(ip: &IpAddr) -> ResultType<String> {
    for interface in default_net::get_interfaces() {
        match ip {
            IpAddr::V4(local_ipv4) => {
                if interface.ipv4.iter().any(|x| x.addr == *local_ipv4) {
                    if let Some(mac_addr) = interface.mac_addr {
                        return Ok(mac_addr.address());
                    }
                }
            }
            IpAddr::V6(local_ipv6) => {
                if interface.ipv6.iter().any(|x| x.addr == *local_ipv6) {
                    if let Some(mac_addr) = interface.mac_addr {
                        return Ok(mac_addr.address());
                    }
                }
            }
        }
    }
    bail!("No interface found for ip: {:?}", ip);
}

// Mainly from https://github.com/shellrow/default-net/blob/cf7ca24e7e6e8e566ed32346c9cfddab3f47e2d6/src/interface/shared.rs#L4
fn get_ipaddr_by_peer<A: ToSocketAddrs>(peer: A) -> Option<IpAddr> {
    let socket = match UdpSocket::bind("0.0.0.0:0") {
        Ok(s) => s,
        Err(_) => return None,
    };

    match socket.connect(peer) {
        Ok(()) => (),
        Err(_) => return None,
    };

    match socket.local_addr() {
        Ok(addr) => return Some(addr.ip()),
        Err(_) => return None,
    };
}

fn create_broadcast_sockets() -> Vec<UdpSocket> {
    let mut ipv4s = Vec::new();
    // TODO: maybe we should use a better way to get ipv4 addresses.
    // But currently, it's ok to use `[Ipv4Addr::UNSPECIFIED]` for discovery.
    // `default_net::get_interfaces()` causes undefined symbols error when `flutter build` on iOS simulator x86_64
    #[cfg(not(any(target_os = "ios")))]
    for interface in default_net::get_interfaces() {
        for ipv4 in &interface.ipv4 {
            ipv4s.push(ipv4.addr.clone());
        }
    }
    ipv4s.push(Ipv4Addr::UNSPECIFIED); // for robustness
    let mut sockets = Vec::new();
    for v4_addr in ipv4s {
        // removing v4_addr.is_private() check, https://github.com/rustdesk/rustdesk/issues/4663
        if let Ok(s) = UdpSocket::bind(SocketAddr::from((v4_addr, 0))) {
            if s.set_broadcast(true).is_ok() {
                sockets.push(s);
            }
        }
    }
    sockets
}

fn send_query(id: &str) -> ResultType<Vec<UdpSocket>> {
    let sockets = create_broadcast_sockets();
    if sockets.is_empty() {
        bail!("Found no bindable ipv4 addresses");
    }

    let mut msg_out = Message::new();
    let peer = PeerDiscovery {
        cmd: "ping".to_owned(),
        id: id.to_owned(),
        ..Default::default()
    };
    msg_out.set_peer_discovery(peer);
    let out = msg_out.write_to_bytes()?;
    let maddr = SocketAddr::from(([255, 255, 255, 255], get_broadcast_port()));
    for socket in &sockets {
        allow_err!(socket.send_to(&out, maddr));
    }
    log::info!("discover ping sent");
    Ok(sockets)
}

fn wait_response(socket: UdpSocket, tx: mpsc::Sender<Reply>) -> ResultType<()> {
    let deadline = Instant::now() + Duration::from_secs(3);

    while let Some(remaining) = deadline.checked_duration_since(Instant::now()) {
        socket.set_read_timeout(Some(remaining.max(Duration::from_millis(1))))?;
        let mut buf = [0; 2048];
        let (len, addr) = match socket.recv_from(&mut buf) {
            Ok(packet) => packet,
            Err(err)
                if matches!(
                    err.kind(),
                    std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                ) =>
            {
                break
            }
            Err(err) => return Err(err.into()),
        };
        let Ok(message) = Message::parse_from_bytes(&buf[..len]) else {
            continue;
        };
        let Some(rendezvous_message::Union::PeerDiscovery(peer)) = message.union else {
            continue;
        };
        if peer.cmd != "pong" {
            continue;
        }
        // Discovery announces device IDs. Addresses and server-qualified IDs are
        // explicit connection targets entered by the user.
        if !crate::common::is_valid_untrusted_peer_id(&peer.id)
            || peer.id.contains('@')
            || crate::common::is_direct_ip_access(&peer.id)
        {
            log::warn!(
                "Ignoring LAN discovery response from {} with invalid peer id",
                addr
            );
            continue;
        }
        // Official clients omit the port even when their direct listener is enabled.
        // Our clients explicitly advertise zero when they have no listener.
        let port = if peer.misc.is_empty() {
            Some((config::RELAY_PORT + 1) as u16)
        } else {
            peer.misc.parse::<u16>().ok().filter(|port| *port != 0)
        };
        let endpoint = port.map(|port| SocketAddr::new(addr.ip(), port));
        tx.send(Reply {
            endpoint,
            peer: config::DiscoveryPeer {
                id: peer.id,
                ip_mac: HashMap::from([(addr.ip().to_string(), peer.mac)]),
                username: peer.username,
                hostname: peer.hostname,
                platform: peer.platform,
                online: true,
            },
        })?;
    }
    Ok(())
}

fn spawn_wait_responses(sockets: Vec<UdpSocket>) -> mpsc::Receiver<Reply> {
    let (tx, rx) = mpsc::channel();
    for socket in sockets {
        let tx = tx.clone();
        std::thread::spawn(move || {
            allow_err!(wait_response(socket, tx));
        });
    }
    rx
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn official_discovery_uses_default_port_and_explicit_zero_disables_direct_access() -> ResultType<()> {
        let receiver = UdpSocket::bind("127.0.0.1:0")?;
        let peer_socket = UdpSocket::bind("127.0.0.1:0")?;
        for (id, misc) in [
            ("123456789", ""),
            ("123456790", "0"),
            ("123456791", "opaque"),
            ("127.0.0.2", ""),
            ("123456792@public", ""),
        ] {
            let mut message = Message::new();
            message.set_peer_discovery(PeerDiscovery {
                cmd: "pong".into(),
                id: id.into(),
                misc: misc.into(),
                ..Default::default()
            });
            peer_socket.send_to(&message.write_to_bytes()?, receiver.local_addr()?)?;
        }
        let (_, online) = collect_peers(spawn_wait_responses(vec![receiver]));
        assert_eq!(online.len(), 3);
        assert_eq!(online["123456789"], Some("127.0.0.1:21118".parse()?));
        assert_eq!(online["123456790"], None);
        assert_eq!(online["123456791"], None);
        Ok(())
    }

    #[test]
    fn udp_discovery_updates_one_card_and_keeps_last_address_offline() -> ResultType<()> {
        let receiver = UdpSocket::bind("127.0.0.1:0")?;
        let receiver_addr = receiver.local_addr()?;
        let peer_socket = UdpSocket::bind("127.0.0.1:0")?;
        let mut reply = Message::new();
        reply.set_peer_discovery(PeerDiscovery {
            cmd: "pong".into(),
            id: "123456789".into(),
            username: "Studio".into(),
            misc: "2888".into(),
            platform: "Windows".into(),
            ..Default::default()
        });
        for _ in 0..2 {
            peer_socket.send_to(&reply.write_to_bytes()?, receiver_addr)?;
        }
        let old = config::DiscoveryPeer {
            id: "123456789".into(),
            username: "old user".into(),
            ..Default::default()
        };
        let mut cached = vec![old.clone(), old];
        let (found, online) = collect_peers(spawn_wait_responses(vec![receiver]));
        assert_eq!(online["123456789"], Some("127.0.0.1:2888".parse()?));
        assert!(merge_scan(&mut cached, found));
        assert_eq!(cached.len(), 1);
        assert_eq!(cached[0].username, "Studio");
        assert!(cached[0].ip_mac.contains_key("127.0.0.1"));
        assert!(merge_scan(&mut cached, HashMap::new()));
        assert!(!cached[0].online);
        assert!(cached[0].ip_mac.contains_key("127.0.0.1"));
        assert!(!merge_scan(&mut cached, HashMap::new()));
        Ok(())
    }
}
