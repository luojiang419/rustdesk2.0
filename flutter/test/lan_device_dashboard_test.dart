import 'dart:convert';
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/device_input_dialog.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Binding extends Fake implements RustdeskImpl {
  List<String> favorites = [];
  final writes = <String>[];
  Completer<void>? pendingWrite;
  @override
  Future<void> mainSetPeerOption(
      {required String id,
      required String key,
      required String value,
      dynamic hint}) async {
    writes.add(value);
    await pendingWrite?.future;
  }

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';
  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';
  @override
  bool isCustomClient({dynamic hint}) => false;
  @override
  bool isDisableAb({dynamic hint}) => false;
  @override
  bool isDisableAccount({dynamic hint}) => false;
  @override
  bool isDisableGroupPanel({dynamic hint}) => false;
  @override
  Future<List<String>> mainGetFav({dynamic hint}) async => favorites;
  @override
  Future<bool> mainPeerHasPassword({required String id, dynamic hint}) async =>
      true;
  @override
  Future<String> mainHandleRelayId({required String id, dynamic hint}) async =>
      id;
  @override
  Future<String> mainGetPeerOption(
          {required String id, required String key, dynamic hint}) async =>
      '';
  @override
  Future<void> mainStoreFav({required List<String> favs, dynamic hint}) async {
    favorites = favs;
  }
}

void main() {
  const id = '123456789';
  final binding = _Binding();
  final discovery = {
    'id': id,
    'username': 'Administrator',
    'hostname': '海珠4-美工c',
    'lanName': '工作站',
    'ip': '192.0.2.10',
    'lanEndpoint': '192.0.2.10:2888',
    'lanOnline': 'true'
  };

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  test('LAN titles use aliases, advertised names and legacy hostnames in order', () {
    expect(Peer.fromJson({...discovery, 'alias': '工作室'}).deviceName, '工作室');
    expect(Peer.fromJson(discovery).deviceName, '工作站');
    final legacy = Map.of(discovery)..remove('lanName');
    expect(Peer.fromJson(legacy).deviceName, '海珠4-美工c');
    expect(Peer.fromJson({...legacy, 'hostname': ''}).deviceName, 'Administrator');
    expect(Peer.fromJson({...legacy, 'hostname': '', 'username': ''}).deviceName, id);
  });

  Future<void> load(Peers model, Map<String, String> row) async {
    await platformFFI.tryHandle({
      'name': model.loadEvent,
      'peers': jsonEncode([row])
    });
  }

  test(
      'favorites and history follow a renamed peer through address and availability changes',
      () async {
    final lan = gFFI.lanPeersModel;
    final saved = [gFFI.favoritePeersModel, gFFI.recentPeersModel];
    await load(lan, discovery);
    for (final list in saved) {
      await load(list, {'id': id, 'username': 'old user'});
      expect(list.peers.single.deviceName, '工作站');
      expect(list.peers.single.online, isTrue);
    }
    await load(lan, {
      ...discovery,
      'lanName': '客厅',
      'ip': '192.0.2.11',
      'lanEndpoint': '',
      'lanOnline': 'false'
    });
    for (final list in saved) {
      final peer = list.peers.single;
      expect(peer.deviceName, '客厅');
      expect(peer.lanIp, '192.0.2.11');
      expect(peer.online, isFalse);
      expect(peer.lanEndpoint, isEmpty);
    }
    await platformFFI.tryHandle(
        {'name': 'callback_query_onlines', 'onlines': id, 'offlines': ''});
    expect(saved.every((list) => list.peers.single.online), isTrue);
    await platformFFI.tryHandle(
        {'name': 'callback_query_onlines', 'onlines': '', 'offlines': id});
    expect(saved.every((list) => !list.peers.single.online), isTrue);
    await load(lan, discovery);
    expect(saved.every((list) => list.peers.single.online), isTrue);
  });

  testWidgets(
      'a single card click starts a session without asking for a password first',
      (tester) async {
    const channel = MethodChannel('mixin.one/flutter_multi_window_channel');
    final messenger = tester.binding.defaultBinaryMessenger;
    final previousDesktopType = desktopType;
    desktopType = DesktopType.remote;
    final connections = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, kWindowConnect);
      connections.add(call.arguments['arguments'] as Map);
      return null;
    });
    addTearDown(() {
      desktopType = previousDesktopType;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await platformFFI
        .tryHandle({'name': gFFI.favoritePeersModel.loadEvent, 'peers': '[]'});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ChangeNotifierProvider<PeerTabModel>.value(
                value: gFFI.peerTabModel,
                child: SizedBox(
                    width: 220,
                    height: 140,
                    child:
                        DiscoveredPeerCard(peer: Peer.fromJson(discovery)))))));
    expect(find.text('192.0.2.10'), findsOneWidget);
    expect(find.text('LAN · Online'), findsOneWidget);
    await tester.tap(find.byTooltip('Add to Favorites'));
    await tester.pumpAndSettle();
    expect(binding.favorites, [id]);
    expect(connections, isEmpty);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('Connect via public server'), findsOneWidget);
    expect(find.text('Forget Password'), findsOneWidget);
    final toggle = find.byType(CupertinoSwitch);
    binding.pendingWrite = Completer<void>();
    await tester.tap(toggle);
    await tester.pump();
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(find.text('Relay · Online'), findsOneWidget);
    await tester.tap(find.text('Always connect via relay'));
    await tester.pump();
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    expect(find.text('LAN · Online'), findsOneWidget);
    expect(binding.writes, ['Y']);
    binding.pendingWrite!.complete();
    await tester.pumpAndSettle();
    expect(binding.writes, ['Y', '']);
    await tester.tapAt(const Offset(790, 590));
    await tester.pumpAndSettle();
    for (final entry
        in {'direct': 'P2P', 'relay': 'Relay', '': 'LAN'}.entries) {
      updatePeerRoute({'id': id, 'connection': 'desktop', 'route': entry.key});
      await tester.pump();
      expect(find.text('${entry.value} · Online'), findsOneWidget);
    }
    await tester.tap(find.text('工作站'));
    await tester.pumpAndSettle();
    expect(connections.single['id'], id);
    expect(connections.single['lanEndpoint'], discovery['lanEndpoint']);
    expect(connections.single['password'], isEmpty);
    expect(find.byType(DeviceInputDialog), findsNothing);
  });

  test('an address favorite uses its discovered device ID for forced relay',
      () async {
    await load(gFFI.lanPeersModel, discovery);
    final endpoint = discovery['lanEndpoint']!;
    await load(gFFI.favoritePeersModel, {'id': endpoint});
    final peer = gFFI.favoritePeersModel.peers.single;
    expect(peer.connectionId(false), endpoint);
    expect(peer.connectionId(true), id);
    updatePeerRoute({'id': id, 'connection': 'remote', 'route': 'relay'});
    expect(peer.activeRoute, PeerRoute.relay);
    updatePeerRoute({'id': id, 'connection': 'remote', 'route': ''});
  });

  testWidgets('clearing the device name restores the default', (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (ctx) => TextButton(
                child: const Text('open'),
                onPressed: () async {
                  result = await showDialog<String>(
                      context: ctx,
                      builder: (_) => DeviceInputDialog(
                          title: 'Device',
                          detail: '192.0.2.10',
                          initialValue: '工作站'));
                }))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result, isEmpty);
  });
}
