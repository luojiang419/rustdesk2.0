import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/desktop/pages/tcp_tunnel_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/tcp_tunnel_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  String saved = '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => saved;

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    saved = value;
  }

  @override
  String mainGetPeerSync({required String id, dynamic hint}) =>
      jsonEncode({'port_forwards': []});

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<bool?> sessionGetRemember(
          {required UuidValue sessionId, dynamic hint}) async =>
      false;
}

class _Session extends Fake implements FFI {
  @override
  final sessionId = const Uuid().v4obj();
  @override
  final dialogManager = OverlayDialogManager();
  int starts = 0;
  int closes = 0;
  Map<Symbol, dynamic> arguments = {};
  Completer<void>? closing;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #start) {
      starts++;
      arguments = invocation.namedArguments;
      return null;
    }
    return super.noSuchMethod(invocation);
  }

  @override
  Future<void> close({bool closeSession = true}) async {
    closes++;
    await closing?.future;
  }
}

void main() {
  late _Binding binding;
  late TcpTunnelModel model;
  late List<_Session> sessions;

  setUp(() {
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    sessions = [];
    model = TcpTunnelModel(createFFI: () {
      final session = _Session();
      sessions.add(session);
      return session;
    });
  });

  tearDown(() {
    model.dispose();
    sessionCloseHandlers.clear();
    Get.reset();
  });

  test('deduplicates devices and keeps authentication scoped to the session',
      () async {
    await model.open('peer-a',
        password: 'secret',
        loginMethod: 'password',
        isSharedPassword: true,
        forceRelay: true,
        connToken: 'token');
    await model.open('peer-b');
    await model.open('peer-a');
    expect(model.peers.length, 2);
    expect(sessions.length, 2);
    expect(model.selectedId, 'peer-a');
    expect(sessions.first.arguments, containsPair(#password, 'secret'));
    expect(sessions.first.arguments, containsPair(#connToken, 'token'));
    expect(sessions.first.arguments, containsPair(#isPortForward, true));
    expect(binding.saved, isNot(contains('secret')));
    expect(binding.saved, isNot(contains('token')));

    model.select('peer-b');
    closeConnection(sessionId: sessions.first.sessionId);
    await Future<void>.delayed(Duration.zero);
    expect(sessions.first.closes, 1);
    expect(sessions.last.closes, 0);
    expect(model.peers.last.ffi, same(sessions.last));
  });

  test('restart waits for the old listener to close and preserves saved state',
      () async {
    await model.open('peer-a');
    final closing = Completer<void>();
    sessions.first.closing = closing;
    final stopped = model.stop(model.peers.single);
    final restarted = model.open('peer-a');
    expect(sessions.length, 1);
    closing.complete();
    await stopped;
    await restarted;
    expect(sessions.length, 2);
    expect(sessions.first.closes, 1);
    expect(model.peers.single.ffi, same(sessions.last));
    expect((jsonDecode(binding.saved) as List).single['enabled'], true);
  });

  test(
      'restores enabled devices and removes devices without erasing peer rules',
      () async {
    binding.saved = jsonEncode([
      {'id': 'peer-a', 'enabled': true, 'forceRelay': true},
      {'id': 'peer-b', 'enabled': false, 'forceRelay': false},
    ]);
    model.restore();
    expect(model.peers.length, 2);
    expect(sessions.length, 1);
    expect(sessions.single.arguments, containsPair(#forceRelay, true));
    await model.remove(model.peers.first);
    expect(sessions.single.closes, 1);
    expect(model.selectedId, 'peer-b');
    expect((jsonDecode(binding.saved) as List).single['id'], 'peer-b');
    expect(model.hasRunningTunnels, false);
  });

  test('hidden main window does not exit while tunnel listeners are enabled',
      () async {
    await model.open('peer-a');
    await onActiveWindowChanged();
    expect(model.hasRunningTunnels, true);
    expect(sessions.single.closes, 0);
  });

  testWidgets('switching main pages and peer selection keeps sessions alive',
      (tester) async {
    final pages = PageController(initialPage: 1);
    await model.open('peer-a');
    await model.open('peer-b');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageView(controller: pages, children: [
          const Text('home'),
          TcpTunnelPage(model: model),
          const Text('settings'),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('peer-b · 已启用'), findsOneWidget);
    pages.jumpToPage(0);
    await tester.pumpAndSettle();
    pages.jumpToPage(2);
    await tester.pumpAndSettle();
    model.select('peer-a');
    pages.jumpToPage(1);
    await tester.pumpAndSettle();
    expect(find.text('peer-a · 已启用'), findsOneWidget);
    expect(sessions.map((s) => s.closes), everyElement(0));
    await tester.tap(find.text('停止'));
    await tester.pumpAndSettle();
    expect(sessions.first.closes, 1);
    expect(sessions.last.closes, 0);
    await tester.tap(find.text('移除设备'));
    await tester.pumpAndSettle();
    expect(find.text('peer-b · 已启用'), findsOneWidget);
    expect(sessions.last.closes, 0);
    await tester.pumpWidget(const SizedBox());
    pages.dispose();
  });

  testWidgets(
      'canceling authentication stops its peer while main tab stays open',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        navigatorKey: globalKey, home: const Scaffold(body: Text('主页'))));
    final tabs = DesktopTabController(tabType: DesktopTabType.main);
    Get.put(tabs);
    await model.open('peer-a');
    await model.open('peer-b');
    wrongPasswordDialog(sessions.first.sessionId, sessions.first.dialogManager,
        'error', 'Connection Error', 'Wrong Password');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sessions.first.closes, 1);
    expect(sessions.last.closes, 0);
    expect(find.text('主页'), findsOneWidget);
    // A callback from the previous session cannot close a main-window tab.
    closeConnection(sessionId: sessions.first.sessionId);
    expect(find.text('主页'), findsOneWidget);
  });
}
