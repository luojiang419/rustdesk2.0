import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/common/widgets/remote_code_field.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String? savedCode;
  String? loginCode;
  bool failSave = false;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async =>
      'false';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    expect(key, 'remote-code');
    if (failSave) throw StateError('The host did not save the remote code');
    savedCode = value;
  }

  @override
  Future<String> mainGetTemporaryPassword({dynamic hint}) async =>
      savedCode == '' ? 'new-code' : savedCode ?? 'old-code';

  @override
  Future<bool?> sessionGetRemember(
          {required SessionID sessionId, dynamic hint}) async =>
      false;

  @override
  Future<void> sessionLogin(
      {required SessionID sessionId,
      required String osUsername,
      required String osPassword,
      required String password,
      required bool remember,
      dynamic hint}) async {
    loginCode = password;
  }
}

void main() {
  final binding = _Binding();
  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  Future<void> openOverlay(WidgetTester tester) async {
    binding.savedCode = null;
    binding.loginCode = null;
    final overlay = OverlayKeyState();
    gFFI.dialogManager.setOverlayState(overlay);
    addTearDown(gFFI.dialogManager.dismissAll);
    await tester.pumpWidget(MaterialApp(
        home: Overlay(
            key: overlay.key,
            initialEntries: [OverlayEntry(builder: (_) => const Scaffold())])));
  }

  Future<void> openRemoteCodeField(WidgetTester tester) async {
    binding.savedCode = null;
    binding.failSave = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RemoteCodeField(
          code: 'old-code',
          onSave: gFFI.serverModel.saveRemoteCode,
        ),
      ),
    ));
  }

  final codes = ['1', '连接码', '!?', '  文本 123  ', '   ', 'a' * 256];
  for (var index = 0; index < codes.length; index++) {
    testWidgets('autosaves the verbatim home remote code, case $index',
        (tester) async {
      await openRemoteCodeField(tester);
      expect(find.text('Remote Code'), findsOneWidget);
      await tester.enterText(find.byType(TextField), codes[index]);
      expect(binding.savedCode, isNull);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(binding.savedCode, codes[index]);
    });
  }

  testWidgets('submitting applies the code immediately', (tester) async {
    await openRemoteCodeField(tester);
    await tester.enterText(find.byType(TextField), 'submitted');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(binding.savedCode, 'submitted');
  });

  testWidgets('clearing the editor keeps the active code', (tester) async {
    await openRemoteCodeField(tester);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 400));
    expect(binding.savedCode, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('old-code'), findsOneWidget);
  });

  testWidgets('refresh applies the new code returned by the host',
      (tester) async {
    await openRemoteCodeField(tester);
    await tester.tap(find.byTooltip('Refresh remote code'));
    await tester.pumpAndSettle();
    expect(binding.savedCode, '');
    expect(find.text('new-code'), findsOneWidget);
  });

  testWidgets('a rejected save displays an error', (tester) async {
    await openRemoteCodeField(tester);
    binding.failSave = true;
    await tester.enterText(find.byType(TextField), 'draft');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(binding.savedCode, isNull);
    expect(find.text('Failed to save remote code'), findsOneWidget);
  });

  testWidgets('connection sends the exact code to authentication',
      (tester) async {
    await openOverlay(tester);
    enterPasswordDialog(gFFI.sessionId, gFFI.dialogManager);
    await tester.pumpAndSettle();
    const code = '  连接码 1  ';
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('OK'));
    await tester.pump();
    expect(binding.loginCode, code);
    gFFI.dialogManager.dismissAll();
    await tester.pumpAndSettle();
  });
}
