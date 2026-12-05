import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'platform_model.dart';
// ignore: depend_on_referenced_packages
import 'package:collection/collection.dart';

enum PeerRoute { lan, direct, relay }

final _activeRoutes = <String, Map<String, PeerRoute>>{}.obs;

PeerRoute? activePeerRoute(String peerId) => _activeRoutes[peerId]?.values.last;

void updatePeerRoute(Map<String, dynamic> event) {
  final id = event['id'] as String;
  final connection = event['connection'] as String;
  final routes = Map<String, PeerRoute>.of(_activeRoutes[id] ?? {});
  if (event['route'] == '') {
    routes.remove(connection);
  } else {
    routes[connection] = PeerRoute.values.byName(event['route'] as String);
  }
  if (routes.isEmpty) {
    _activeRoutes.remove(id);
  } else {
    _activeRoutes[id] = routes;
  }
}

class Peer {
  final String id;
  String hash; // personal ab hash password
  String password; // shared ab password
  String username; // pc username
  String hostname;
  String platform;
  String alias;
  List<dynamic> tags;
  bool forceAlwaysRelay = false;
  String rdpPort;
  String rdpUsername;
  bool _serverOnline = false;
  bool? lanOnline;
  String lanIp = '';
  String lanEndpoint = '';
  String lanName = '';
  String? lanPeerId;

  PeerRoute? get activeRoute => activePeerRoute(id) ??
      (lanPeerId == null || lanPeerId == id ? null : activePeerRoute(lanPeerId!));

  // An address-based favorite needs the discovered device ID to use a relay.
  String connectionId(bool forceRelay) => forceRelay ? lanPeerId ?? id : id;

  bool get online => lanOnline == true || _serverOnline;
  set online(bool value) => _serverOnline = value;

  String get deviceName {
    for (final name in [alias, lanName, hostname, username]) {
      if (name.isNotEmpty) return name;
    }
    return id;
  }

  String loginName; //login username
  String device_group_name;
  String note;
  bool? sameServer;

  String getId() {
    if (alias != '') {
      return alias;
    }
    return id;
  }

  Peer.fromJson(Map<String, dynamic> json)
      : id = json['id'] ?? '',
        hash = json['hash'] ?? '',
        password = json['password'] ?? '',
        username = json['username'] ?? '',
        hostname = json['hostname'] ?? '',
        platform = json['platform'] ?? '',
        alias = json['alias'] ?? '',
        tags = json['tags'] ?? [],
        forceAlwaysRelay = json['forceAlwaysRelay'] == 'true',
        rdpPort = json['rdpPort'] ?? '',
        rdpUsername = json['rdpUsername'] ?? '',
        loginName = json['loginName'] ?? '',
        device_group_name = json['device_group_name'] ?? '',
        note = json['note'] is String ? json['note'] : '',
        sameServer = json['same_server'] {
    if (json.containsKey('lanOnline')) {
      lanOnline = json['lanOnline'] == 'true';
      lanIp = json['ip'] ?? '';
      final announced = json['lanName'] as String? ?? '';
      lanName = announced.isNotEmpty
          ? announced
          : hostname.isNotEmpty
              ? hostname
              : username;
      lanEndpoint = json['lanEndpoint'] ?? '';
    }
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      "id": id,
      "hash": hash,
      "password": password,
      "username": username,
      "hostname": hostname,
      "platform": platform,
      "alias": alias,
      "tags": tags,
      "forceAlwaysRelay": forceAlwaysRelay.toString(),
      "rdpPort": rdpPort,
      "rdpUsername": rdpUsername,
      'loginName': loginName,
      'device_group_name': device_group_name,
      'note': note,
      'same_server': sameServer,
    };
  }

  Map<String, dynamic> toCustomJson({required bool includingHash}) {
    var res = <String, dynamic>{
      "id": id,
      "username": username,
      "hostname": hostname,
      "platform": platform,
      "alias": alias,
      "tags": tags,
    };
    if (includingHash) {
      res['hash'] = hash;
    }
    return res;
  }

  Map<String, dynamic> toGroupCacheJson() {
    return <String, dynamic>{
      "id": id,
      "username": username,
      "hostname": hostname,
      "platform": platform,
      "login_name": loginName,
      "device_group_name": device_group_name,
    };
  }

  Peer({
    required this.id,
    required this.hash,
    required this.password,
    required this.username,
    required this.hostname,
    required this.platform,
    required this.alias,
    required this.tags,
    required this.forceAlwaysRelay,
    required this.rdpPort,
    required this.rdpUsername,
    required this.loginName,
    required this.device_group_name,
    required this.note,
    this.sameServer,
  });

  Peer.loading()
      : this(
          id: '...',
          hash: '',
          password: '',
          username: '...',
          hostname: '...',
          platform: '...',
          alias: '',
          tags: [],
          forceAlwaysRelay: false,
          rdpPort: '',
          rdpUsername: '',
          loginName: '',
          device_group_name: '',
          note: '',
        );
  bool equal(Peer other) {
    return id == other.id &&
        hash == other.hash &&
        password == other.password &&
        username == other.username &&
        hostname == other.hostname &&
        platform == other.platform &&
        alias == other.alias &&
        tags.equals(other.tags) &&
        forceAlwaysRelay == other.forceAlwaysRelay &&
        rdpPort == other.rdpPort &&
        rdpUsername == other.rdpUsername &&
        device_group_name == other.device_group_name &&
        loginName == other.loginName &&
        note == other.note;
  }

  factory Peer.copy(Peer other) {
    final peer = Peer(
        id: other.id,
        hash: other.hash,
        password: other.password,
        username: other.username,
        hostname: other.hostname,
        platform: other.platform,
        alias: other.alias,
        tags: other.tags.toList(),
        forceAlwaysRelay: other.forceAlwaysRelay,
        rdpPort: other.rdpPort,
        rdpUsername: other.rdpUsername,
        loginName: other.loginName,
        device_group_name: other.device_group_name,
        note: other.note,
        sameServer: other.sameServer);
    peer._serverOnline = other._serverOnline;
    peer.lanOnline = other.lanOnline;
    peer.lanName = other.lanName;
    peer.lanIp = other.lanIp;
    peer.lanEndpoint = other.lanEndpoint;
    peer.lanPeerId = other.lanPeerId;
    return peer;
  }
}

enum UpdateEvent { online, load }

typedef GetInitPeers = RxList<Peer> Function();

class Peers extends ChangeNotifier {
  final String name;
  final String loadEvent;
  final Peers? lanSource;
  List<Peer> peers = List.empty(growable: true);
  // Part of the peers that are not in the rest peers list.
  // When there're too many peers, we may want to load the front 100 peers first,
  // so we can see peers in UI quickly. `restPeerIds` is the rest peers' ids.
  // And then load all peers later.
  List<String> restPeerIds = List.empty(growable: true);
  final GetInitPeers? getInitPeers;
  UpdateEvent event = UpdateEvent.load;
  static const _cbQueryOnlines = 'callback_query_onlines';

  Peers(
      {required this.name,
      required this.getInitPeers,
      required this.loadEvent,
      this.lanSource}) {
    lanSource?.addListener(_onLanChanged);
    peers = getInitPeers?.call() ?? [];
    platformFFI.registerEventHandler(_cbQueryOnlines, name, (evt) async {
      _updateOnlineState(evt);
    });
    platformFFI.registerEventHandler(loadEvent, name, (evt) async {
      _updatePeers(evt);
    });
  }

  @override
  void dispose() {
    lanSource?.removeListener(_onLanChanged);
    platformFFI.unregisterEventHandler(_cbQueryOnlines, name);
    platformFFI.unregisterEventHandler(loadEvent, name);
    super.dispose();
  }

  Peer getByIndex(int index) {
    if (index < peers.length) {
      return peers[index];
    } else {
      return Peer.loading();
    }
  }

  int getPeersCount() {
    return peers.length;
  }

  void _updateOnlineState(Map<String, dynamic> evt) {
    int changedCount = 0;
    evt['onlines'].split(',').forEach((online) {
      for (var i = 0; i < peers.length; i++) {
        if (peers[i].id == online) {
          if (!peers[i]._serverOnline) {
            changedCount += 1;
            peers[i].online = true;
          }
        }
      }
    });

    evt['offlines'].split(',').forEach((offline) {
      for (var i = 0; i < peers.length; i++) {
        if (peers[i].id == offline) {
          if (peers[i]._serverOnline) {
            changedCount += 1;
            peers[i].online = false;
          }
        }
      }
    });

    if (changedCount > 0) {
      event = UpdateEvent.online;
      notifyListeners();
    }
  }

  void _updatePeers(Map<String, dynamic> evt) {
    final onlineStates = _getOnlineStates();
    if (getInitPeers != null) {
      peers = getInitPeers?.call() ?? [];
    } else {
      peers = _decodePeers(evt['peers']);
    }

    restPeerIds = [];
    if (evt['ids'] != null) {
      restPeerIds = (evt['ids'] as String).split(',');
    }

    for (var peer in peers) {
      final state = onlineStates[peer.id];
      peer.online = state != null && state != false;
    }
    _mergeLan();
    event = UpdateEvent.load;
    notifyListeners();
  }

  void _onLanChanged() {
    if (_mergeLan()) {
      event = UpdateEvent.online;
      notifyListeners();
    }
  }

  bool _mergeLan() {
    final source = lanSource;
    if (source == null) return false;
    final byId = {for (final peer in source.peers) peer.id: peer};
    final byEndpoint = {
      for (final peer in source.peers)
        if (peer.lanEndpoint.isNotEmpty) peer.lanEndpoint: peer
    };
    var changed = false;
    for (final peer in peers) {
      final lan = byId[peer.id] ?? byEndpoint[peer.id];
      final endpoint = lan?.lanEndpoint ?? '';
      final name = lan?.lanName ?? '';
      final ip = lan?.lanIp ?? '';
      if (peer.lanOnline != lan?.lanOnline ||
          peer.lanPeerId != lan?.id ||
          peer.lanName != name ||
          peer.lanIp != ip ||
          peer.lanEndpoint != endpoint) {
        peer.lanOnline = lan?.lanOnline;
        peer.lanPeerId = lan?.id;
        peer.lanName = name;
        peer.lanIp = ip;
        peer.lanEndpoint = endpoint;
        changed = true;
      }
    }
    return changed;
  }

  Map<String, bool> _getOnlineStates() {
    var onlineStates = <String, bool>{};
    for (var peer in peers) {
      onlineStates[peer.id] = peer._serverOnline;
    }
    return onlineStates;
  }

  List<Peer> _decodePeers(String peersStr) {
    try {
      if (peersStr == "") return [];
      List<dynamic> peers = json.decode(peersStr);
      return peers.map((peer) {
        return Peer.fromJson(peer as Map<String, dynamic>);
      }).toList();
    } catch (e) {
      debugPrint('peers(): $e');
    }
    return [];
  }
}
