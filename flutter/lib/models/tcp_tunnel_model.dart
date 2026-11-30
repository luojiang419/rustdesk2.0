import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kTcpTunnelPeersOption = 'tcp-tunnel-peers';

class TcpTunnelPeer {
  TcpTunnelPeer(this.id, {this.forceRelay = false});

  final String id;
  bool forceRelay;
  FFI? ffi;
  Future<void>? stopping;
}

/// Owns tunnel sessions independently of the selected main-window page.
class TcpTunnelModel extends ChangeNotifier {
  TcpTunnelModel({FFI Function()? createFFI})
      : _createFFI = createFFI ?? (() => FFI(null));

  final FFI Function() _createFFI;
  final List<TcpTunnelPeer> peers = [];
  String? selectedId;

  bool get hasRunningTunnels => peers.any((peer) => peer.ffi != null);

  void restore() {
    final saved = bind.mainGetLocalOption(key: kTcpTunnelPeersOption);
    if (saved.isEmpty) return;
    for (final item in jsonDecode(saved) as List) {
      final peer =
          TcpTunnelPeer(item['id'], forceRelay: item['forceRelay'] == true);
      peers.add(peer);
      if (item['enabled'] == true) _start(peer);
    }
    selectedId = peers.isEmpty ? null : peers.first.id;
    notifyListeners();
  }

  Future<void> open(String id,
      {String? password,
      String loginMethod = '',
      bool? isSharedPassword,
      bool? forceRelay,
      String? connToken}) async {
    final peer = peers.firstWhere((peer) => peer.id == id, orElse: () {
      final peer = TcpTunnelPeer(id, forceRelay: forceRelay ?? false);
      peers.add(peer);
      return peer;
    });
    await peer.stopping;
    if (peer.ffi == null) {
      peer.forceRelay = forceRelay ?? peer.forceRelay;
      _start(peer,
          password: password,
          loginMethod: loginMethod,
          isSharedPassword: isSharedPassword,
          connToken: connToken);
    }
    selectedId = id;
    notifyListeners();
    await _save();
  }

  void select(String id) {
    selectedId = id;
    notifyListeners();
  }

  void _start(TcpTunnelPeer peer,
      {String? password,
      String loginMethod = '',
      bool? isSharedPassword,
      String? connToken}) {
    final ffi = _createFFI();
    peer.ffi = ffi;
    sessionCloseHandlers[ffi.sessionId] = () => unawaited(stop(peer));
    ffi.start(peer.id,
        isPortForward: true,
        password: password,
        loginMethod: loginMethod,
        isSharedPassword: isSharedPassword,
        forceRelay: peer.forceRelay,
        connToken: connToken);
  }

  Future<void> stop(TcpTunnelPeer peer) async {
    final ffi = peer.ffi;
    if (ffi == null) return peer.stopping;
    peer.ffi = null;
    sessionCloseHandlers.remove(ffi.sessionId);
    ffi.dialogManager.dismissAll();
    peer.stopping = ffi.close();
    notifyListeners();
    await peer.stopping;
    peer.stopping = null;
    notifyListeners();
    await _save();
  }

  Future<void> remove(TcpTunnelPeer peer) async {
    await stop(peer);
    peers.remove(peer);
    if (selectedId == peer.id) {
      selectedId = peers.isEmpty ? null : peers.first.id;
    }
    notifyListeners();
    await _save();
  }

  Future<void> _save() => bind.mainSetLocalOption(
      key: kTcpTunnelPeersOption,
      value: jsonEncode(peers
          .map((peer) => {
                'id': peer.id,
                'forceRelay': peer.forceRelay,
                'enabled': peer.ffi != null,
              })
          .toList()));

  @override
  void dispose() {
    for (final peer in peers) {
      final ffi = peer.ffi;
      if (ffi != null) {
        sessionCloseHandlers.remove(ffi.sessionId);
        ffi.dialogManager.dismissAll();
        unawaited(ffi.close());
      }
    }
    super.dispose();
  }
}
