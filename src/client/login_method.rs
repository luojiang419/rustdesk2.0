use super::LoginConfigHandler;

#[derive(Default, PartialEq, Eq)]
pub(super) enum LoginMethod {
    #[default]
    Automatic,
    RequestApproval,
}

impl LoginConfigHandler {
    pub(crate) fn set_login_method(&mut self, method: &str) -> bool {
        self.login_method = match method {
            "request-approval" => LoginMethod::RequestApproval,
            _ => return false,
        };
        true
    }

    pub(crate) fn skips_saved_password(&self) -> bool {
        self.login_method != LoginMethod::Automatic
    }

    pub(crate) fn get_login_method(&self) -> &'static str {
        match self.login_method {
            LoginMethod::Automatic => "",
            LoginMethod::RequestApproval => "request-approval",
        }
    }
}

#[cfg(all(test, feature = "flutter"))]
mod tests {
    use crate::{client, flutter::FlutterHandler, ui_session_interface::Session};
    use base::message_proto::{Hash, Message, PeerInfo};
    use hbb_common::{
        config::PeerConfig, protobuf::Message as _, rendezvous_proto::ConnType, tcp::FramedStream,
        tokio, Stream,
    };

    async fn connection() -> (Stream, Stream) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let client = tokio::net::TcpStream::connect(addr).await.unwrap();
        let (socket, addr) = listener.accept().await.unwrap();
        (
            Stream::Tcp(FramedStream::from(client, listener.local_addr().unwrap())),
            Stream::Tcp(FramedStream::from(socket, addr)),
        )
    }

    async fn received_password(peer: &mut Stream) -> Vec<u8> {
        let bytes = peer.next_timeout(3000).await.unwrap().unwrap();
        Message::parse_from_bytes(&bytes)
            .unwrap()
            .login_request()
            .password
            .to_vec()
    }

    #[tokio::test]
    async fn password_is_remembered_after_login_and_reused_in_a_new_session(
    ) -> hbb_common::ResultType<()> {
        use hbb_common::sha2::{Digest, Sha256};

        let id = format!("remember-password-test-{}", uuid::Uuid::new_v4());
        let new_session = || {
            let session = Session::<FlutterHandler>::default();
            session.lc.write().unwrap().initialize(
                id.clone(),
                ConnType::DEFAULT_CONN,
                None,
                false,
                None,
                None,
                None,
                "",
            );
            session
        };
        let code = " 连接码 ";
        let mut hash = Hash {
            salt: "salt".into(),
            challenge: "first challenge".into(),
            ..Default::default()
        };
        let (mut stream, mut peer) = connection().await;
        let mut trust = Default::default();
        let session = new_session();
        assert!(session.get_remember());
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "",
                hash.clone(),
                &session,
                &mut trust,
                &mut stream,
            )
            .await
        );
        assert!(received_password(&mut peer).await.is_empty());
        client::handle_login_from_ui(
            session.lc.clone(),
            String::new(),
            String::new(),
            code.into(),
            session.get_remember(),
            &mut trust,
            &mut stream,
        )
        .await?;
        let first_response = received_password(&mut peer).await;
        assert!(PeerConfig::load(&id).password.is_empty());
        assert!(!first_response.is_empty());
        session.lc.write().unwrap().handle_peer_info(&PeerInfo::default());
        let stored_hash = Sha256::digest([code.as_bytes(), hash.salt.as_bytes()].concat());
        assert_eq!(PeerConfig::load(&id).password, stored_hash[..]);

        let session = new_session();
        hash.challenge = "second challenge".into();
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "",
                hash.clone(),
                &session,
                &mut trust,
                &mut stream,
            )
            .await
        );
        let expected = Sha256::digest([stored_hash.as_slice(), hash.challenge.as_bytes()].concat());
        assert_eq!(received_password(&mut peer).await, expected[..]);

        assert!(client::handle_login_error(
            session.lc.clone(),
            client::LOGIN_MSG_PASSWORD_WRONG,
            &session,
        ));
        client::handle_login_from_ui(
            session.lc.clone(),
            String::new(),
            String::new(),
            "changed code".into(),
            false,
            &mut trust,
            &mut stream,
        )
        .await?;
        assert!(!received_password(&mut peer).await.is_empty());
        assert!(!session.get_remember());
        session.lc.write().unwrap().handle_peer_info(&PeerInfo::default());
        assert!(PeerConfig::load(&id).password.is_empty());
        PeerConfig::remove(&id);
        Ok(())
    }

    #[tokio::test]
    async fn lan_card_connects_to_advertised_port_with_original_id_and_password(
    ) -> hbb_common::ResultType<()> {
        use hbb_common::sha2::{Digest, Sha256};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let endpoint = listener.local_addr()?;
        let session = Session::<FlutterHandler>::default();
        {
            let mut lc = session.lc.write().unwrap();
            lc.id = "123456789".into();
            lc.lan_endpoint = Some(endpoint);
        }
        let ((mut stream, direct, _, _, transport), _) =
            client::Client::start("123456789", "", "", ConnType::DEFAULT_CONN, session.clone())
                .await?;
        assert!(direct);
        assert_eq!(transport, client::Client::LAN_TCP);
        let (socket, _) = listener.accept().await?;
        let mut remote = Stream::Tcp(FramedStream::from(socket, endpoint));
        let hash = Hash {
            salt: "salt".into(),
            challenge: "challenge".into(),
            ..Default::default()
        };
        let code = " test code ";
        assert!(
            client::handle_hash(
                session.lc.clone(),
                code,
                hash,
                &session,
                &mut Default::default(),
                &mut stream
            )
            .await
        );
        let bytes = remote.next_timeout(3000).await.unwrap()?;
        let request = Message::parse_from_bytes(&bytes)?;
        let login = request.login_request();
        assert_eq!(login.username, "123456789");
        let salted = Sha256::digest([code.as_bytes(), b"salt"].concat());
        let expected = Sha256::digest([salted.as_slice(), b"challenge"].concat());
        assert_eq!(login.password.as_ref(), expected.as_slice());
        Ok(())
    }

    // Run against an isolated official desktop with a virtual display, forwarded to localhost.
    #[tokio::test]
    #[ignore = "requires a running official RustDesk test peer"]
    async fn official_desktop_accepts_lan_login_and_delivers_video() -> hbb_common::ResultType<()> {
        use base::message_proto::message;
        use hbb_common::anyhow::{anyhow, bail, ensure};
        use std::{env, net::SocketAddr, time::Duration};

        let port = env::var("RUSTDESK_INTEROP_PORT")?.parse::<u16>()?;
        let id = env::var("RUSTDESK_INTEROP_ID")?;
        let password = env::var("RUSTDESK_INTEROP_PASSWORD")?;
        ensure!(!password.is_empty(), "fixture needs a password");
        let endpoint = SocketAddr::from(([127, 0, 0, 1], port));
        let session = Session::<FlutterHandler>::default();
        session.lc.write().unwrap().id = id;
        // Use only the loopback fixture, even if its server is down.
        let socket = tokio::net::TcpStream::connect(endpoint).await?;
        let mut stream = Stream::Tcp(FramedStream::from(socket, endpoint));
        tokio::time::timeout(Duration::from_secs(30), async {
            let mut logged_in = false;
            loop {
                let bytes = stream
                    .next()
                    .await
                    .ok_or_else(|| anyhow!("peer closed"))??;
                match Message::parse_from_bytes(&bytes)?.union {
                    Some(message::Union::Hash(hash)) => {
                        ensure!(
                            client::handle_hash(
                                session.lc.clone(),
                                &password,
                                hash,
                                &session,
                                &mut Default::default(),
                                &mut stream
                            )
                            .await
                        );
                    }
                    Some(message::Union::LoginResponse(response)) => {
                        ensure!(
                            response.has_peer_info(),
                            "login failed: {}",
                            response.error()
                        );
                        let peer = response.peer_info();
                        ensure!(!peer.displays.is_empty(), "peer has no test display");
                        println!(
                            "Logged in to official {} {}, {} display(s)",
                            peer.platform,
                            peer.version,
                            peer.displays.len()
                        );
                        logged_in = true;
                    }
                    Some(message::Union::VideoFrame(frame)) => {
                        ensure!(logged_in && frame.union.is_some());
                        println!("Received a video frame from display {}", frame.display);
                        return Ok(());
                    }
                    Some(message::Union::Misc(misc)) if misc.has_close_reason() => {
                        bail!("peer disconnected: {}", misc.close_reason());
                    }
                    _ => {}
                }
            }
        })
        .await?
    }

    #[test]
    fn session_creation_initializes_login_method() {
        let remote_id = hbb_common::config::LocalConfig::get_remote_id();
        for method in ["", "request-approval"] {
            let session_id = uuid::Uuid::new_v4();
            let result = crate::flutter_ffi::session_add_sync(
                session_id,
                format!("login-method-init-{}", session_id),
                false,
                false,
                false,
                false,
                false,
                String::new(),
                false,
                String::new(),
                false,
                None,
                method.to_owned(),
            );
            let monitor_session_id = uuid::Uuid::new_v4();
            let monitor_result = crate::flutter_ffi::session_add_existed_sync(
                format!("login-method-init-{}", session_id),
                monitor_session_id,
                vec![0],
                false,
            );
            let methods = [session_id, monitor_session_id].map(|id| {
                crate::flutter_ffi::session_get_common_sync(
                    id,
                    "login_method".to_owned(),
                    String::new(),
                )
                .0
            });
            crate::flutter::sessions::remove_session_by_session_id(&monitor_session_id);
            let session = crate::flutter::sessions::remove_session_by_session_id(&session_id);
            hbb_common::config::LocalConfig::set_remote_id(&remote_id);
            assert!(result.0.is_empty(), "{}", result.0);
            assert!(monitor_result.0.is_empty(), "{}", monitor_result.0);
            assert_eq!(methods, [Some(method.to_owned()), Some(method.to_owned())]);
            let session = session.unwrap();
            let request = session
                .lc
                .read()
                .unwrap()
                .create_login_msg(String::new(), String::new(), vec![1; 32]);
            assert_eq!(
                request.login_request().password.is_empty(),
                method == "request-approval"
            );
        }
    }

    #[tokio::test]
    async fn configured_passwords_are_skipped_only_for_the_selected_connection() {
        for conn_type in [
            ConnType::DEFAULT_CONN,
            ConnType::FILE_TRANSFER,
            ConnType::VIEW_CAMERA,
            ConnType::PORT_FORWARD,
            ConnType::RDP,
            ConnType::TERMINAL,
        ] {
            for skip in [false, true] {
                let session = Session::<FlutterHandler>::default();
                {
                    let mut lc = session.lc.write().unwrap();
                    lc.id = format!("skip-saved-password-test-{}", uuid::Uuid::new_v4());
                    lc.conn_type = conn_type;
                    lc.config.password = vec![1; 32];
                    lc.password = vec![2; 32];
                    lc.shared_password = Some("shared password".into());
                    let token = lc.get_conn_token();
                    if skip {
                        assert!(lc.set_login_method("request-approval"));
                    }
                    assert_eq!(lc.get_conn_token(), token);
                    let request = lc.create_login_msg(String::new(), String::new(), vec![4; 32]);
                    assert_eq!(request.login_request().password.is_empty(), skip);
                }
                let (mut stream, mut peer) = connection().await;
                assert!(
                    client::handle_hash(
                        session.lc.clone(),
                        "preset password",
                        Hash {
                            salt: "salt".into(),
                            challenge: "challenge".into(),
                            ..Default::default()
                        },
                        &session,
                        &mut Default::default(),
                        &mut stream,
                    )
                    .await
                );
                let password = received_password(&mut peer).await;
                assert_eq!(password.is_empty(), skip);
            }
        }
    }

    #[tokio::test]
    async fn admin_terminal_waits_for_os_credentials_before_requesting_approval() {
        let session = Session::<FlutterHandler>::default();
        {
            let mut lc = session.lc.write().unwrap();
            lc.conn_type = ConnType::TERMINAL;
            lc.is_terminal_admin = true;
            assert!(lc.set_login_method("request-approval"));
        }
        let (mut stream, mut peer) = connection().await;
        let mut trust = Default::default();
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "preset password",
                Hash::default(),
                &session,
                &mut trust,
                &mut stream,
            )
            .await
        );
        assert!(peer.next_timeout(50).await.is_none());
        client::handle_login_from_ui(
            session.lc.clone(),
            "administrator".into(),
            "os password".into(),
            String::new(),
            false,
            &mut trust,
            &mut stream,
        )
        .await
        .unwrap();
        let bytes = peer.next_timeout(3000).await.unwrap().unwrap();
        let message = Message::parse_from_bytes(&bytes).unwrap();
        let login = message.login_request();
        assert!(login.password.is_empty());
        assert_eq!(login.os_login.username, "administrator");
        assert_eq!(login.os_login.password, "os password");
    }

    #[test]
    fn request_approval_does_not_save_personal_ab_password() {
        for request_approval in [false, true] {
            let mut lc = client::LoginConfigHandler::default();
            lc.id = format!("request-approval-ab-password-test-{}", uuid::Uuid::new_v4());
            lc.password = vec![3; 32];
            lc.password_source = client::PasswordSource::PersonalAb(lc.password.clone());
            if request_approval {
                assert!(lc.set_login_method("request-approval"));
            }
            lc.handle_peer_info(&PeerInfo::default());
            let saved = PeerConfig::load(&lc.id).password;
            PeerConfig::remove(&lc.id);
            assert_eq!(
                saved,
                if request_approval {
                    Vec::new()
                } else {
                    lc.password
                }
            );
        }
    }

    #[tokio::test]
    async fn request_approval_preserves_saved_password() {
        let (mut stream, mut peer) = connection().await;
        let id = format!("skip-saved-password-test-{}", uuid::Uuid::new_v4());
        let mut config = PeerConfig::default();
        config.password = vec![3; 32];
        config.store(&id);
        let session = Session::<FlutterHandler>::default();
        {
            let mut lc = session.lc.write().unwrap();
            lc.initialize(
                id.clone(),
                ConnType::DEFAULT_CONN,
                None,
                false,
                None,
                None,
                None,
                "",
            );
            assert!(!lc.set_login_method("password"));
            assert!(lc.set_login_method("request-approval"));
        }
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "",
                Hash::default(),
                &session,
                &mut Default::default(),
                &mut stream,
            )
            .await
        );
        let first = received_password(&mut peer).await;
        assert!(first.is_empty());
        session
            .lc
            .write()
            .unwrap()
            .handle_peer_info(&PeerInfo::default());
        let saved = PeerConfig::load(&id).password;
        PeerConfig::remove(&id);
        assert_eq!(saved, config.password);
    }
}
