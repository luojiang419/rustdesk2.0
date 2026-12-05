use hbb_common::{
    config::{Config, CONNECT_TIMEOUT, RELAY_PORT, RENDEZVOUS_PORT},
    futures::future::{join, join_all},
    socket_client::{check_port, connect_tcp},
    tokio,
};
use serde_derive::{Deserialize, Serialize};
use std::{collections::HashMap, process::Command, time::Instant};

pub const OPTION_SERVER_PROFILES: &str = "server-profiles";
pub const OPTION_AUTO_SERVER_SWITCH_THRESHOLD_MS: &str = "auto-server-switch-threshold-ms";
pub const DEFAULT_AUTO_SERVER_SWITCH_THRESHOLD_MS: u64 = 300;

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ServerProfile {
    pub id: String,
    pub name: String,
    pub id_server: String,
    pub relay_server: String,
    pub api_server: String,
    pub key: String,
    #[serde(default = "default_enabled")]
    pub enabled: bool,
    #[serde(default)]
    pub preferred: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ServerProfileStatus {
    pub id: String,
    pub id_server: String,
    pub relay_server: String,
    pub latency_ms: i64,
    pub error: String,
    pub relay_latency_ms: i64,
    pub relay_error: String,
}

fn default_enabled() -> bool {
    true
}

fn trim_end_slash(input: &str) -> String {
    input.trim().trim_end_matches('/').to_owned()
}

pub fn normalize_server(input: &str) -> String {
    trim_end_slash(input)
}

fn normalize_key(input: &str) -> String {
    input.trim().to_owned()
}

fn profile_id_for(server: &str, index: usize) -> String {
    let mut id: String = server
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() {
                c.to_ascii_lowercase()
            } else {
                '-'
            }
        })
        .collect();
    while id.contains("--") {
        id = id.replace("--", "-");
    }
    let id = id.trim_matches('-');
    if id.is_empty() {
        format!("server-{}", index + 1)
    } else {
        format!("server-{}-{}", index + 1, id)
    }
}

fn sanitize_profiles(mut profiles: Vec<ServerProfile>) -> Vec<ServerProfile> {
    let mut out = Vec::new();
    for (idx, mut profile) in profiles.drain(..).enumerate() {
        profile.id_server = normalize_server(&profile.id_server);
        profile.relay_server = normalize_server(&profile.relay_server);
        profile.api_server = normalize_server(&profile.api_server);
        profile.key = normalize_key(&profile.key);
        profile.name = profile.name.trim().to_owned();
        if profile.id_server.is_empty() {
            continue;
        }
        if profile.name.is_empty() {
            profile.name = profile.id_server.clone();
        }
        if profile.id.trim().is_empty() {
            profile.id = profile_id_for(&profile.id_server, idx);
        } else {
            profile.id = profile.id.trim().to_owned();
        }
        if !out
            .iter()
            .any(|existing: &ServerProfile| existing.id_server == profile.id_server)
        {
            out.push(profile);
        }
    }
    normalize_preferred(&mut out);
    out
}

fn normalize_preferred(profiles: &mut [ServerProfile]) {
    let preferred_index = profiles
        .iter()
        .position(|profile| profile.enabled && profile.preferred)
        .or_else(|| profiles.iter().position(|profile| profile.enabled));
    for (idx, profile) in profiles.iter_mut().enumerate() {
        profile.preferred = profile.enabled && Some(idx) == preferred_index;
    }
}

fn enabled_profiles_from(profiles: &[ServerProfile]) -> Vec<ServerProfile> {
    let preferred_index = profiles
        .iter()
        .position(|profile| profile.enabled && profile.preferred);
    let mut enabled = Vec::new();
    if let Some(index) = preferred_index {
        enabled.push(profiles[index].clone());
    }
    enabled.extend(
        profiles
            .iter()
            .enumerate()
            .filter(|(index, profile)| {
                profile.enabled && !profile.id_server.is_empty() && Some(*index) != preferred_index
            })
            .map(|(_, profile)| profile.clone()),
    );
    enabled
}

fn decode_profiles(json: &str) -> Vec<ServerProfile> {
    if json.trim().is_empty() {
        return Vec::new();
    }
    serde_json::from_str::<Vec<ServerProfile>>(json)
        .map(sanitize_profiles)
        .unwrap_or_default()
}

fn encode_profiles(profiles: &[ServerProfile]) -> String {
    serde_json::to_string(profiles).unwrap_or_default()
}

fn legacy_profile_from_options() -> Option<ServerProfile> {
    let id_server = normalize_server(&Config::get_option("custom-rendezvous-server"));
    let relay_server = normalize_server(&Config::get_option("relay-server"));
    let api_server = normalize_server(&Config::get_option("api-server"));
    let key = normalize_key(&Config::get_option("key"));
    if id_server.is_empty() && relay_server.is_empty() && api_server.is_empty() && key.is_empty() {
        return None;
    }
    Some(ServerProfile {
        id: profile_id_for(&id_server, 0),
        name: if id_server.is_empty() {
            "Server 1".to_owned()
        } else {
            id_server.clone()
        },
        id_server,
        relay_server,
        api_server,
        key,
        enabled: true,
        preferred: true,
    })
}

fn apply_profile_options(options: &mut HashMap<String, String>, profiles: &[ServerProfile]) {
    let enabled = enabled_profiles_from(profiles);
    let servers = enabled
        .iter()
        .map(|profile| profile.id_server.clone())
        .collect::<Vec<_>>()
        .join(",");
    let primary = enabled.first();
    for (key, value) in [
        ("rendezvous-servers", servers.as_str()),
        (
            "custom-rendezvous-server",
            primary.map_or("", |p| p.id_server.as_str()),
        ),
        (
            "relay-server",
            primary.map_or("", |p| p.relay_server.as_str()),
        ),
        ("api-server", primary.map_or("", |p| p.api_server.as_str())),
        ("key", primary.map_or("", |p| p.key.as_str())),
    ] {
        if value.is_empty() {
            options.remove(key);
        } else {
            options.insert(key.to_owned(), value.to_owned());
        }
    }
    options.insert(OPTION_SERVER_PROFILES.to_owned(), encode_profiles(profiles));
    options
        .entry(OPTION_AUTO_SERVER_SWITCH_THRESHOLD_MS.to_owned())
        .or_insert_with(|| DEFAULT_AUTO_SERVER_SWITCH_THRESHOLD_MS.to_string());
}

pub fn get_profiles() -> Vec<ServerProfile> {
    let mut profiles = decode_profiles(&Config::get_option(OPTION_SERVER_PROFILES));
    if profiles.is_empty() {
        if let Some(profile) = legacy_profile_from_options() {
            profiles.push(profile);
        }
    }
    profiles
}

pub fn get_profiles_json() -> String {
    encode_profiles(&get_profiles())
}

pub fn save_profiles(profiles: Vec<ServerProfile>) -> String {
    let profiles = sanitize_profiles(profiles);
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    let mut options = crate::ipc::get_options();
    #[cfg(any(target_os = "android", target_os = "ios"))]
    let mut options = Config::get_options();
    apply_profile_options(&mut options, &profiles);
    #[cfg(target_os = "android")]
    let _restart = crate::ipc::CheckIfRestart::new();
    crate::ui_interface::set_options(options);
    encode_profiles(&get_profiles())
}

pub fn save_profiles_json(json: &str) -> String {
    match serde_json::from_str(json) {
        Ok(profiles) => save_profiles(profiles),
        Err(err) => {
            hbb_common::log::error!("Invalid server profiles: {err}");
            get_profiles_json()
        }
    }
}

pub fn auto_switch_threshold_ms() -> u64 {
    Config::get_option(OPTION_AUTO_SERVER_SWITCH_THRESHOLD_MS)
        .parse::<u64>()
        .unwrap_or(DEFAULT_AUTO_SERVER_SWITCH_THRESHOLD_MS)
}

pub fn enabled_profiles() -> Vec<ServerProfile> {
    enabled_profiles_from(&get_profiles())
}

fn endpoint_matches(configured: &str, endpoint: &str, default_port: i32) -> bool {
    let configured = normalize_server(configured);
    let endpoint = normalize_server(endpoint);
    if configured.is_empty() || endpoint.is_empty() {
        return false;
    }
    configured == endpoint
        || check_port(configured, default_port) == check_port(endpoint, default_port)
}

pub fn key_for_server(server: &str) -> Option<String> {
    key_for_server_from(&get_profiles(), server)
}

fn key_for_server_from(profiles: &[ServerProfile], server: &str) -> Option<String> {
    enabled_profiles_from(profiles)
        .into_iter()
        .find(|profile| endpoint_matches(&profile.id_server, server, RENDEZVOUS_PORT))
        .map(|profile| {
            if profile.key.is_empty() {
                hbb_common::config::RS_PUB_KEY.to_owned()
            } else {
                profile.key
            }
        })
}

pub fn relay_for_server(server: &str) -> Option<String> {
    relay_for_server_from(&get_profiles(), server)
}

fn relay_for_server_from(profiles: &[ServerProfile], server: &str) -> Option<String> {
    enabled_profiles_from(profiles)
        .into_iter()
        .find(|profile| endpoint_matches(&profile.id_server, server, RENDEZVOUS_PORT))
        .map(|profile| profile.relay_server)
}

pub fn api_for_server(server: &str) -> String {
    api_for_server_from(&get_profiles(), server)
}

fn api_for_server_from(profiles: &[ServerProfile], server: &str) -> String {
    enabled_profiles_from(profiles)
        .into_iter()
        .find(|profile| endpoint_matches(&profile.id_server, server, RENDEZVOUS_PORT))
        .map(|profile| profile.api_server)
        .unwrap_or_default()
}

pub fn import_profiles_from_doc(path: &str) -> String {
    let Ok(content) = std::fs::read_to_string(path) else {
        return get_profiles_json();
    };
    let mut profiles = Vec::new();
    let mut pending_server = String::new();
    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        let lower = line.to_ascii_lowercase();
        if lower.starts_with("key") || line.starts_with("key：") || line.starts_with("key:") {
            let key = line
                .split_once('：')
                .or_else(|| line.split_once(':'))
                .map(|(_, value)| value.trim())
                .unwrap_or_default();
            if !pending_server.is_empty() {
                let idx = profiles.len();
                profiles.push(ServerProfile {
                    id: profile_id_for(&pending_server, idx),
                    name: pending_server.clone(),
                    id_server: pending_server.clone(),
                    relay_server: pending_server.clone(),
                    api_server: String::new(),
                    key: key.to_owned(),
                    enabled: true,
                    preferred: false,
                });
                pending_server.clear();
            }
        } else {
            pending_server = normalize_server(line);
        }
    }
    if profiles.is_empty() {
        get_profiles_json()
    } else {
        save_profiles(profiles)
    }
}

#[hbb_common::tokio::main(flavor = "current_thread")]
pub async fn test_profiles_latency_json(json: String) -> String {
    let profiles = sanitize_profiles(decode_profiles(&json));
    let futs = profiles.into_iter().map(|profile| async move {
        let id = profile.id;
        let id_server = profile.id_server;
        let relay_server = profile.relay_server;
        let ((latency_ms, error), (relay_latency_ms, relay_error)) = join(
            test_endpoint_latency(&id_server, RENDEZVOUS_PORT),
            test_endpoint_latency(&relay_server, RELAY_PORT),
        )
        .await;
        ServerProfileStatus {
            id,
            id_server,
            relay_server,
            latency_ms,
            error,
            relay_latency_ms,
            relay_error,
        }
    });
    serde_json::to_string(&join_all(futs).await).unwrap_or_default()
}

async fn test_endpoint_latency(server: &str, default_port: i32) -> (i64, String) {
    if server.is_empty() {
        return (-1, String::new());
    }
    if let Some(host) = ping_host_for_endpoint(server) {
        if let Ok(latency_ms) = ping_latency_ms(host).await {
            return (latency_ms, String::new());
        }
    }
    let start = Instant::now();
    match connect_tcp(check_port(server, default_port), CONNECT_TIMEOUT).await {
        Ok(_) => (elapsed_millis_at_least_one(start), String::new()),
        Err(err) => (-1, err.to_string()),
    }
}

async fn ping_latency_ms(host: String) -> Result<i64, String> {
    let output = tokio::task::spawn_blocking(move || ping_command(&host).output())
        .await
        .map_err(|err| err.to_string())?
        .map_err(|err| err.to_string())?;
    let mut text = String::from_utf8_lossy(&output.stdout).to_string();
    if !output.stderr.is_empty() {
        text.push('\n');
        text.push_str(&String::from_utf8_lossy(&output.stderr));
    }
    if let Some(latency_ms) = parse_ping_latency_ms(&text) {
        return Ok(latency_ms);
    }
    Err(if output.status.success() {
        "Unable to parse ping latency".to_owned()
    } else {
        format!("Ping failed: {}", output.status)
    })
}

fn ping_command(host: &str) -> Command {
    let mut command = Command::new("ping");
    #[cfg(target_os = "windows")]
    {
        command.args(["-n", "1", "-w", "1000", host]);
    }
    #[cfg(target_os = "macos")]
    {
        command.args(["-c", "1", "-W", "1000", host]);
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        command.args(["-c", "1", "-W", "1", host]);
    }
    command
}

fn ping_host_for_endpoint(endpoint: &str) -> Option<String> {
    let mut endpoint = normalize_server(endpoint);
    if endpoint.is_empty() {
        return None;
    }
    if let Some((_, rest)) = endpoint.split_once("://") {
        endpoint = rest.to_owned();
    }
    if let Some((_, rest)) = endpoint.rsplit_once('@') {
        endpoint = rest.to_owned();
    }
    if let Some((host, _)) = endpoint.split_once('/') {
        endpoint = host.to_owned();
    }
    if let Some((host, _)) = endpoint.split_once('?') {
        endpoint = host.to_owned();
    }
    if let Some((host, _)) = endpoint.split_once('#') {
        endpoint = host.to_owned();
    }
    if endpoint.starts_with('[') {
        if let Some(end) = endpoint.find(']') {
            let host = endpoint[1..end].trim();
            return (!host.is_empty()).then(|| host.to_owned());
        }
    }
    if endpoint.matches(':').count() == 1 {
        if let Some((host, _)) = endpoint.split_once(':') {
            endpoint = host.to_owned();
        }
    }
    let endpoint = endpoint.trim();
    (!endpoint.is_empty()).then(|| endpoint.to_owned())
}

fn parse_ping_latency_ms(output: &str) -> Option<i64> {
    let bytes = output.as_bytes();
    let mut pos = 0;
    while pos + 1 < bytes.len() {
        if bytes[pos].eq_ignore_ascii_case(&b'm') && bytes[pos + 1].eq_ignore_ascii_case(&b's') {
            if let Some(value) = parse_number_before_ms(&output[..pos]) {
                return Some(value);
            }
            pos += 2;
        } else {
            pos += 1;
        }
    }
    None
}

fn parse_number_before_ms(input: &str) -> Option<i64> {
    let bytes = input.as_bytes();
    let mut end = bytes.len();
    while end > 0 && bytes[end - 1].is_ascii_whitespace() {
        end -= 1;
    }
    let mut start = end;
    while start > 0 {
        let b = bytes[start - 1];
        if b.is_ascii_digit() || b == b'.' || b == b',' {
            start -= 1;
        } else {
            break;
        }
    }
    if start == end {
        return None;
    }
    let value = input[start..end].replace(',', ".");
    let value = value.parse::<f64>().ok()?;
    if !value.is_finite() || value < 0.0 {
        return None;
    }
    Some((value.ceil() as i64).max(1))
}

fn elapsed_millis_at_least_one(start: Instant) -> i64 {
    (start.elapsed().as_millis() as i64).max(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_doc_profiles() {
        let path = std::env::temp_dir().join("rustdesk-server-profiles-test.md");
        std::fs::write(
            &path,
            "115.231.35.105\nkey：abc=\n\n81.71.49.16\nkey:def=\n",
        )
        .unwrap();
        let content = std::fs::read_to_string(&path).unwrap();
        let mut profiles = Vec::new();
        let mut pending_server = String::new();
        for raw_line in content.lines() {
            let line = raw_line.trim();
            if line.is_empty() {
                continue;
            }
            let lower = line.to_ascii_lowercase();
            if lower.starts_with("key") || line.starts_with("key：") || line.starts_with("key:") {
                let key = line
                    .split_once('：')
                    .or_else(|| line.split_once(':'))
                    .map(|(_, value)| value.trim())
                    .unwrap_or_default();
                if !pending_server.is_empty() {
                    let idx = profiles.len();
                    profiles.push(ServerProfile {
                        id: profile_id_for(&pending_server, idx),
                        name: pending_server.clone(),
                        id_server: pending_server.clone(),
                        relay_server: pending_server.clone(),
                        api_server: String::new(),
                        key: key.to_owned(),
                        enabled: true,
                        preferred: false,
                    });
                    pending_server.clear();
                }
            } else {
                pending_server = normalize_server(line);
            }
        }
        assert_eq!(profiles.len(), 2);
        assert_eq!(profiles[0].id_server, "115.231.35.105");
        assert_eq!(profiles[0].key, "abc=");
        assert_eq!(profiles[1].id_server, "81.71.49.16");
        assert_eq!(profiles[1].key, "def=");
    }

    #[test]
    fn sanitize_deduplicates_servers() {
        let profiles = sanitize_profiles(vec![
            ServerProfile {
                id_server: " example.com/ ".to_owned(),
                enabled: true,
                ..Default::default()
            },
            ServerProfile {
                id_server: "example.com".to_owned(),
                enabled: true,
                ..Default::default()
            },
        ]);
        assert_eq!(profiles.len(), 1);
        assert_eq!(profiles[0].id_server, "example.com");
    }

    #[test]
    fn old_json_defaults_first_enabled_profile_to_preferred() {
        let profiles = decode_profiles(
            r#"[
                {
                    "id":"a",
                    "name":"A",
                    "idServer":"a.example.test",
                    "relayServer":"relay-a.example.test",
                    "apiServer":"",
                    "key":"key-a",
                    "enabled":true
                },
                {
                    "id":"b",
                    "name":"B",
                    "idServer":"b.example.test",
                    "relayServer":"relay-b.example.test",
                    "apiServer":"",
                    "key":"key-b",
                    "enabled":true
                }
            ]"#,
        );

        assert_eq!(profiles.len(), 2);
        assert!(profiles[0].preferred);
        assert!(!profiles[1].preferred);
    }

    #[test]
    fn sanitize_keeps_only_first_enabled_preferred_profile() {
        let profiles = sanitize_profiles(vec![
            ServerProfile {
                id: "a".to_owned(),
                id_server: "a.example.test".to_owned(),
                enabled: true,
                preferred: true,
                ..Default::default()
            },
            ServerProfile {
                id: "b".to_owned(),
                id_server: "b.example.test".to_owned(),
                enabled: true,
                preferred: true,
                ..Default::default()
            },
        ]);

        assert!(profiles[0].preferred);
        assert!(!profiles[1].preferred);
    }

    #[test]
    fn disabled_preferred_falls_back_to_next_enabled_profile() {
        let profiles = sanitize_profiles(vec![
            ServerProfile {
                id: "a".to_owned(),
                id_server: "a.example.test".to_owned(),
                enabled: false,
                preferred: true,
                ..Default::default()
            },
            ServerProfile {
                id: "b".to_owned(),
                id_server: "b.example.test".to_owned(),
                enabled: true,
                ..Default::default()
            },
        ]);

        assert!(!profiles[0].preferred);
        assert!(profiles[1].preferred);
    }

    #[test]
    fn enabled_profiles_are_returned_preferred_first() {
        let profiles = sanitize_profiles(vec![
            ServerProfile {
                id: "a".to_owned(),
                id_server: "a.example.test".to_owned(),
                enabled: true,
                ..Default::default()
            },
            ServerProfile {
                id: "b".to_owned(),
                id_server: "b.example.test".to_owned(),
                relay_server: "relay-b.example.test".to_owned(),
                key: "key-b".to_owned(),
                enabled: true,
                preferred: true,
                ..Default::default()
            },
        ]);
        let enabled = enabled_profiles_from(&profiles);

        assert_eq!(enabled[0].id_server, "b.example.test");
        assert_eq!(enabled[1].id_server, "a.example.test");
        assert_eq!(
            relay_for_server_from(&profiles, "b.example.test").as_deref(),
            Some("relay-b.example.test")
        );
        assert_eq!(
            key_for_server_from(&profiles, "b.example.test").as_deref(),
            Some("key-b")
        );
        assert_eq!(
            key_for_server_from(&profiles, "a.example.test:21116").as_deref(),
            Some(hbb_common::config::RS_PUB_KEY)
        );
        assert_eq!(
            relay_for_server_from(&profiles, "a.example.test:21116").as_deref(),
            Some("")
        );
        assert_eq!(relay_for_server_from(&profiles, "other.example.test"), None);
    }

    #[test]
    fn disabling_the_last_profile_restores_official_server_defaults() {
        let mut profile = ServerProfile {
            enabled: true,
            id_server: "private.example.test".into(),
            relay_server: "relay.example.test".into(),
            key: "private-server-key".into(),
            ..Default::default()
        };
        let mut options = HashMap::from([("unrelated".into(), "keep".into())]);
        apply_profile_options(&mut options, std::slice::from_ref(&profile));
        assert_eq!(options["custom-rendezvous-server"], profile.id_server);
        profile.enabled = false;
        apply_profile_options(&mut options, std::slice::from_ref(&profile));
        for key in [
            "rendezvous-servers",
            "custom-rendezvous-server",
            "relay-server",
            "api-server",
            "key",
        ] {
            assert!(!options.contains_key(key));
        }
        assert_eq!(options["unrelated"], "keep");
        assert_eq!(
            decode_profiles(&options[OPTION_SERVER_PROFILES]),
            sanitize_profiles(vec![profile])
        );
    }

    #[test]
    fn status_serializes_relay_latency_fields() {
        let status = ServerProfileStatus {
            id: "server-a".to_owned(),
            id_server: "id.example.test".to_owned(),
            relay_server: "relay.example.test".to_owned(),
            latency_ms: 42,
            error: String::new(),
            relay_latency_ms: 51,
            relay_error: String::new(),
        };
        let value = serde_json::to_value(status).unwrap();
        assert_eq!(value["idServer"], "id.example.test");
        assert_eq!(value["relayServer"], "relay.example.test");
        assert_eq!(value["latencyMs"], 42);
        assert_eq!(value["relayLatencyMs"], 51);
    }

    #[test]
    fn extracts_ping_host_from_endpoint() {
        assert_eq!(
            ping_host_for_endpoint("example.com:21117").as_deref(),
            Some("example.com")
        );
        assert_eq!(
            ping_host_for_endpoint("[2001:db8::1]:21117").as_deref(),
            Some("2001:db8::1")
        );
        assert_eq!(
            ping_host_for_endpoint("https://user:pass@example.com:21117/path").as_deref(),
            Some("example.com")
        );
        assert_eq!(
            ping_host_for_endpoint("2001:db8::2").as_deref(),
            Some("2001:db8::2")
        );
    }

    #[test]
    fn parses_ping_latency_outputs() {
        assert_eq!(
            parse_ping_latency_ms("Reply from 8.8.8.8: bytes=32 time=14ms TTL=117"),
            Some(14)
        );
        assert_eq!(
            parse_ping_latency_ms("来自 8.8.8.8 的回复: 字节=32 时间=15ms TTL=117"),
            Some(15)
        );
        assert_eq!(
            parse_ping_latency_ms("64 bytes from 8.8.8.8: icmp_seq=1 ttl=117 time=0.42 ms"),
            Some(1)
        );
        assert_eq!(
            parse_ping_latency_ms("Reply from 127.0.0.1: bytes=32 time<1ms TTL=128"),
            Some(1)
        );
        assert_eq!(parse_ping_latency_ms("Request timed out."), None);
    }
}
