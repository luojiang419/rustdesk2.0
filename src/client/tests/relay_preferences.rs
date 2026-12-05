use super::*;
use crate::flutter::FlutterHandler;

#[test]
fn a_login_or_reconnect_does_not_restore_a_cleared_card_preference() {
    crate::trusted_devices::tests::initialize_config();
    let id = Uuid::new_v4().to_string();
    let key = "force-always-relay".to_owned();
    crate::ui_interface::set_peer_option(id.clone(), key.clone(), "Y".to_owned());
    let mut login = LoginConfigHandler::default();
    login.initialize(
        id.clone(),
        ConnType::DEFAULT_CONN,
        None,
        false,
        None,
        None,
        None,
        "",
    );
    assert!(login.peer_relay);

    crate::ui_interface::set_peer_option(id.clone(), key.clone(), String::new());
    login.handle_peer_info(&PeerInfo::new());
    let saved = PeerConfig::load(&id);
    assert!(!saved.options.contains_key(&key));
    login.configure_relay_for_round(false, &saved);
    assert!(!login.peer_relay);

    login.configure_relay_for_round(true, &saved);
    assert!(login.peer_relay);
    login.handle_peer_info(&PeerInfo::new());
    assert!(!PeerConfig::load(&id).options.contains_key(&key));
    PeerConfig::remove(&id);
}

#[tokio::test]
async fn a_relay_only_address_never_dials_the_direct_listener() {
    crate::trusted_devices::tests::initialize_config();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap().to_string();
    for forced in [true, false] {
        let session = Session::<FlutterHandler>::default();
        session.lc.write().unwrap().initialize(
            address.clone(),
            ConnType::DEFAULT_CONN,
            None,
            forced,
            None,
            None,
            None,
            "",
        );
        let result = Client::start(&address, "", "", ConnType::DEFAULT_CONN, session).await;
        if forced {
            assert_eq!(
                result.err().unwrap().to_string(),
                "Forced relay requires a device ID"
            );
        } else {
            assert!(result.unwrap().0 .1);
            listener.accept().await.unwrap();
        }
    }
}
