import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String? savedCode;
  String? loginCode;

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
  Future<bool> mainSetPermanentPasswordWithResult(
      {required String password, dynamic hint}) async {
    savedCode = password;
    return true;
  }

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

  final codes = [
    '1',
    '123456',
    'abc',
    '连接码',
    '!?',
    '  文本 123  ',
    '   ',
    'a' * 256
  ];
  for (var index = 0; index < codes.length; index++) {
    testWidgets('saves arbitrary connection code verbatim, case $index',
        (tester) async {
      await openOverlay(tester);
      setPasswordDialog();
      await tester.pumpAndSettle();
      expect(find.byType(Chip), findsNothing);
      await tester.enterText(find.byType(TextField).at(0), codes[index]);
      await tester.enterText(find.byType(TextField).at(1), codes[index]);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(binding.savedCode, codes[index]);
      expect(find.text('Set Password'), findsNothing);
    });
  }

  testWidgets('confirmation compares the full code including spaces',
      (tester) async {
    await openOverlay(tester);
    setPasswordDialog();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '1 ');
    await tester.enterText(find.byType(TextField).at(1), '1');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(binding.savedCode, isNull);
    expect(find.textContaining('The confirmation is not identical.'),
        findsOneWidget);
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
