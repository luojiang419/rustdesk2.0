import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/tcp_tunnel_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _LocalOptions extends Fake implements RustdeskImpl {
  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {}
}

// Use the production core and real sockets without starting a desktop service
// or writing the user's tunnel-manager preferences.
class _NativeSession extends Fake implements FFI {
  _NativeSession(this.core);
  final RustdeskImpl core;
  @override
  final sessionId = const Uuid().v4obj();
  @override
  final dialogManager = OverlayDialogManager();
  StreamSubscription<EventToUI>? events;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #start) {
      final id = invocation.positionalArguments.first as String;
      expect(
          core.sessionAddSync(
              sessionId: sessionId,
              id: id,
              isFileTransfer: false,
              isViewCamera: false,
              isPortForward: true,
              isRdp: false,
              isTerminal: false,
              switchUuid: '',
              forceRelay: false,
              password: '',
              isSharedPassword: false,
              loginMethod: ''),
          '');
      events = core.sessionStart(sessionId: sessionId, id: id).listen((_) {});
      return null;
    }
    return super.noSuchMethod(invocation);
  }

  @override
  Future<void> close({bool closeSession = true}) async {
    await core.sessionClose(sessionId: sessionId);
    // The generated bridge emits a close event rather than closing its stream.
    // Production FFI also leaves this subscription to the bridge.
  }
}

Future<bool> _isListening(int port) async {
  try {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await probe.close();
    return false;
  } on SocketException catch (error) {
    if (error.osError?.errorCode != (Platform.isMacOS ? 48 : 10048)) rethrow;
    return true;
  }
}

Future<void> _waitForListener(int port, bool listening) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (await _isListening(port) == listening) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail('Port $port did not reach listening=$listening');
}

void main() {
  final dll = Platform.environment['RUSTDESK_TUNNEL_NATIVE_DLL'];
  test('native listeners survive page inactivity and restart from saved rules',
      () async {
    final core = RustdeskImpl(DynamicLibrary.open(dll!));
    await core.mainInit(
        appDir: Directory.systemTemp.path, customClientConfig: '');
    platformFFI.setBindingForTesting(_LocalOptions());
    final id = 'codex-tcp-smoke-${DateTime.now().microsecondsSinceEpoch}';
    final reservation =
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = reservation.port;
    await reservation.close();
    final model = TcpTunnelModel(createFFI: () => _NativeSession(core));
    try {
      await model.open(id);
      // sessionStart installs the native sender asynchronously.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await core.sessionAddPortForward(
          sessionId: model.peers.single.ffi!.sessionId,
          localPort: port,
          remoteHost: 'localhost',
          remotePort: 80);
      await _waitForListener(port, true);
      model.select(id);
      await onActiveWindowChanged();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await _isListening(port), true);
      await model.stop(model.peers.single);
      await _waitForListener(port, false);
      await model.open(id);
      await _waitForListener(port, true);
      await model.stop(model.peers.single);
      await _waitForListener(port, false);
    } finally {
      await model.stop(model.peers.single);
      model.dispose();
      await core.mainRemovePeer(id: id);
    }
  },
      skip: dll == null
          ? '设置 RUSTDESK_TUNNEL_NATIVE_DLL 后执行原生动态库监听验证'
          : false);
}
