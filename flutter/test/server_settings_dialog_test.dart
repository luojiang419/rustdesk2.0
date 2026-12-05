import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class _ServerBinding extends Fake implements RustdeskImpl {
  String profiles = '[]';
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<String> mainGetServerProfiles({dynamic hint}) async => profiles;

  @override
  Future<String> mainSaveServerProfiles(
      {required String json, dynamic hint}) async {
    profiles = json;
    return json;
  }

  @override
  String mainGetCommonSync({required String key, dynamic hint}) =>
      '{"url":"https://api.example.test"}';

  @override
  Future<String> mainImportServerProfilesFromDoc(
          {required String path, dynamic hint}) async =>
      '[]';

  @override
  Future<String> mainTestServerProfiles(
          {required String json, dynamic hint}) async =>
      '[]';
}

class _ConfigPicker extends FilePicker {
  final String text;
  _ConfigPicker(this.text);

  @override
  Future<FilePickerResult?> pickFiles(
      {String? dialogTitle,
      String? initialDirectory,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
      Function(FilePickerStatus)? onFileLoading,
      bool allowCompression = true,
      bool allowMultiple = false,
      bool withData = false,
      bool withReadStream = false,
      bool lockParentWindow = false}) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    return FilePickerResult(
        [PlatformFile(name: 'servers.json', size: bytes.length, bytes: bytes)]);
  }
}

void main() {
  testWidgets('add server stays reachable in a short desktop window',
      (tester) async {
    platformFFI.setBindingForTesting(_ServerBinding());
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final overlay = OverlayKeyState();
    final manager = OverlayDialogManager()..setOverlayState(overlay);
    addTearDown(manager.dismissAll);
    await tester.pumpWidget(MaterialApp(
      home: Overlay(
        key: overlay.key,
        initialEntries: [OverlayEntry(builder: (_) => const Scaffold())],
      ),
    ));
    showServerSettings(manager, (callback) => callback());
    await tester.pumpAndSettle();

    expect(find.text('Add').hitTestable(), findsOneWidget);
    expect(find.text('Import server config').hitTestable(), findsOneWidget);
    expect(find.text('Export').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsOneWidget);
    expect(find.text('Key'), findsOneWidget);
    manager.dismissAll();
    await tester.pumpAndSettle();
  });

  testWidgets('profile editor preserves focus and composing text during refresh',
      (tester) async {
    final binding = _ServerBinding()
      ..profiles = '[{"id":"a","name":"Office","idServer":"server.test","enabled":false}]';
    platformFFI.setBindingForTesting(binding);
    final overlay = OverlayKeyState();
    final manager = OverlayDialogManager()..setOverlayState(overlay);
    addTearDown(manager.dismissAll);
    await tester.pumpWidget(MaterialApp(
      home: Overlay(key: overlay.key, initialEntries: [
        OverlayEntry(builder: (_) => const Scaffold()),
      ]),
    ));
    showServerSettings(manager, (callback) => callback());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    final name = find.byType(EditableText).first;
    await tester.showKeyboard(name);
    const composing = TextEditingValue(
      text: 'Office-bei',
      selection: TextSelection.collapsed(offset: 10),
      composing: TextRange(start: 7, end: 10),
    );
    tester.testTextInput.updateEditingValue(composing);
    await tester.pump();
    // The server list and its editor occupy separate overlay entries.
    final scope = FocusScope.of(tester.element(name));
    for (final dialog in tester.elementList(find.byType(CustomAlertDialog))) {
      dialog.markNeedsBuild();
      await tester.pump();
      await tester.pump();
    }
    expect(FocusScope.of(tester.element(name)), same(scope));
    final field = tester.widget<EditableText>(name);
    expect(field.focusNode.hasPrimaryFocus, isTrue);
    expect(field.controller.value, composing);
    tester.testTextInput.updateEditingValue(const TextEditingValue(
      text: 'Office-北京',
      selection: TextSelection.collapsed(offset: 9),
    ));
    await tester.pump();
    expect(field.controller.text, 'Office-北京');
    await tester.showKeyboard(find.byType(EditableText).at(1));
    field.focusNode.requestFocus();
    await tester.pump();
    expect(field.controller.selection, const TextSelection.collapsed(offset: 9));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(serverProfilesFromJson(binding.profiles).single.name, 'Office');
    manager.dismissAll();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('exports all profiles to the clipboard without modifying them',
      (tester) async {
    final binding = _ServerBinding()
      ..profiles =
          '[{"id":"keep","name":"备用","idServer":"keep.example.test","enabled":false,"key":"keep-key"}]';
    final original = binding.profiles;
    platformFFI.setBindingForTesting(binding);
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final overlay = OverlayKeyState();
    final manager = OverlayDialogManager()..setOverlayState(overlay);
    addTearDown(manager.dismissAll);
    await tester.pumpWidget(MaterialApp(
        home: Overlay(
            key: overlay.key,
            initialEntries: [OverlayEntry(builder: (_) => const Scaffold())])));
    showServerSettings(manager, (callback) => callback());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.text('Save').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Copy to clipboard'));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsOneWidget);
    expect(jsonDecode(copied!),
        jsonDecode(serverProfilesToJson(serverProfilesFromJson(original))));
    expect(binding.profiles, original);
    manager.dismissAll();
    await tester.pumpAndSettle();
  });

  for (final source in ['clipboard', 'file']) {
    testWidgets('imports $source configuration through visible controls',
        (tester) async {
      final binding = _ServerBinding()
        ..profiles =
            '[{"id":"keep","idServer":"keep.example.test","enabled":false,"key":"keep-key"}]';
      platformFFI.setBindingForTesting(binding);
      const config = '[{"idServer":"new.example.test","key":"new-key"}]';
      final oldPicker = FilePicker.platform;
      FilePicker.platform = _ConfigPicker(config);
      addTearDown(() => FilePicker.platform = oldPicker);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async =>
              call.method == 'Clipboard.getData' ? {'text': config} : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final overlay = OverlayKeyState();
      final manager = OverlayDialogManager()..setOverlayState(overlay);
      addTearDown(manager.dismissAll);
      await tester.pumpWidget(MaterialApp(
          home: Overlay(key: overlay.key, initialEntries: [
        OverlayEntry(builder: (_) => const Scaffold())
      ])));
      showServerSettings(manager, (callback) => callback());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import server config'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(source == 'file' ? 'Open' : 'Paste'));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          config);
      await tester.tap(find.text('Import server config').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final profiles = serverProfilesFromJson(binding.profiles);
      expect(profiles.map((profile) => profile.idServer),
          ['keep.example.test', 'new.example.test']);
      expect(profiles.first.key, 'keep-key');
      expect(profiles.last.key, 'new-key');
      manager.dismissAll();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  test('server profile json roundtrip keeps independent server key', () {
    final profile = ServerProfileConfig(
      id: 'server-a',
      name: 'Primary',
      idServer: ' 192.0.2.10 ',
      relayServer: '192.0.2.10',
      apiServer: 'https://api.example.test',
      key: 'AbCdR1c1E=',
      enabled: true,
      preferred: true,
    );

    final decoded = serverProfilesFromJson(serverProfilesToJson([profile]));

    expect(decoded, hasLength(1));
    expect(decoded.first.id, 'server-a');
    expect(decoded.first.idServer, '192.0.2.10');
    expect(decoded.first.key, 'AbCdR1c1E=');
    expect(decoded.first.enabled, isTrue);
    expect(decoded.first.preferred, isTrue);
  });

  test('server profile json defaults first enabled profile to preferred', () {
    final decoded = serverProfilesFromJson('''
      [
        {"id":"server-a","idServer":"a.example.test","enabled":true},
        {"id":"server-b","idServer":"b.example.test","enabled":true}
      ]
    ''');

    expect(decoded, hasLength(2));
    expect(decoded[0].preferred, isTrue);
    expect(decoded[1].preferred, isFalse);
  });

  test('server profile preferences keep only one enabled preferred', () {
    final normalized = normalizeServerProfilePreferences([
      ServerProfileConfig(
        id: 'server-a',
        idServer: 'a.example.test',
        enabled: true,
        preferred: true,
      ),
      ServerProfileConfig(
        id: 'server-b',
        idServer: 'b.example.test',
        enabled: true,
        preferred: true,
      ),
    ]);

    expect(normalized[0].preferred, isTrue);
    expect(normalized[1].preferred, isFalse);
  });

  test('server profile preferences fall back when preferred is disabled', () {
    final normalized = normalizeServerProfilePreferences([
      ServerProfileConfig(
        id: 'server-a',
        idServer: 'a.example.test',
        enabled: false,
        preferred: true,
      ),
      ServerProfileConfig(
        id: 'server-b',
        idServer: 'b.example.test',
        enabled: true,
      ),
    ]);

    expect(normalized[0].preferred, isFalse);
    expect(normalized[1].preferred, isTrue);
  });

  test('server profile latency parses relay result', () {
    final latency = ServerProfileLatency.fromJson({
      'id': 'server-a',
      'idServer': 'id.example.test',
      'relayServer': 'relay.example.test',
      'latencyMs': 42,
      'error': '',
      'relayLatencyMs': 51,
      'relayError': '',
    });

    expect(latency.id, 'server-a');
    expect(latency.idServer, 'id.example.test');
    expect(latency.relayServer, 'relay.example.test');
    expect(latency.latencyMs, 42);
    expect(latency.relayLatencyMs, 51);
    expect(latency.relayError, '');
  });

  testWidgets('server settings text fields preserve literal input',
      (tester) async {
    final controller = TextEditingController(text: 'AbCdR1c1E=');
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: serverSettingsTextFormField(
          label: 'Key',
          controller: controller,
          errorMsg: '',
          autofocus: true,
        ),
      ),
    ));

    final textField = tester.widget<TextField>(find.byType(TextField));

    expect(textField.controller, controller);
    expect(textField.autofocus, isTrue);
    expect(textField.keyboardType, TextInputType.visiblePassword);
    expect(textField.textCapitalization, TextCapitalization.none);
    expect(textField.autocorrect, isFalse);
    expect(textField.enableSuggestions, isFalse);
    expect(textField.smartDashesType, SmartDashesType.disabled);
    expect(textField.smartQuotesType, SmartQuotesType.disabled);
    expect(textField.enableIMEPersonalizedLearning, isFalse);
    expect(
      textField.spellCheckConfiguration,
      const SpellCheckConfiguration.disabled(),
    );
  });
}
