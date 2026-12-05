import 'dart:async';
import 'dart:convert';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/modelscope_update.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final calls = <String>[];
  Completer<String>? pending;
  String? failAction;
  bool available = true;
  String checkOption = '';
  Map<String, dynamic> data = {
    'currentVersion': '1.5.3',
    'latestVersion': '',
    'available': false,
    'downloaded': false,
    'notes': '',
    'message': '尚未检查更新',
    'kind': 'portable',
    'source':
        'https://modelscope.cn/models/jiangjiang419/rustdesk2-updates/resolve/master/updates/latest.json',
  };
  @override
  String mainGetLocalOption({required String key, dynamic hint}) => checkOption;
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async {
    calls.add(key);
    if (pending != null && key.endsWith('-check')) return pending!.future;
    if (failAction != null && key.contains(failAction!)) {
      return jsonEncode({'error': '操作失败，请重试'});
    }
    if (key.endsWith('-check')) {
      data.addAll({
        'latestVersion': '1.5.4',
        'available': available,
        'notes': '配置管理与连接码累计更新',
        'message': '发现新版本'
      });
    } else if (key.contains('-download-')) {
      data.addAll(
          {'downloaded': true, 'phase': 'ready', 'message': '更新已下载并校验，可以安装'});
    } else if (key.contains('-install-')) {
      data.addAll({'phase': 'installing', 'message': '正在退出并安装更新'});
    }
    return jsonEncode(data);
  }
}

void main() {
  late _Binding binding;
  setUp(() {
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    rustdeskUpdater.info.clear();
    rustdeskUpdater.busy.value = false;
  });

  Future<void> openPage(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        navigatorKey: globalKey,
        home: const Scaffold(body: ModelScopeUpdatePage())));
    await tester.pumpAndSettle();
  }

  testWidgets('manual check prepares the package and one click installs it',
      (tester) async {
    await openPage(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.5.4'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.text('配置管理与连接码累计更新')),
        findsOneWidget);
    expect(binding.calls.where((c) => c.contains('-install-')), isEmpty);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(
        binding.calls,
        containsAllInOrder([
          'modelscope-update-check',
          'modelscope-update-download-1.5.4',
          'modelscope-update-install-1.5.4',
        ]));
    expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '立即更新'))
            .onPressed,
        isNull);
    // The native installer exits the process here in the desktop client.
    globalKey.currentState!.pop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'automatic checks prompt once per version and later allows manual install',
      (tester) async {
    await openPage(tester);
    final updater = RustDeskUpdater();
    unawaited(updater.checkAndPrompt(automatic: true));
    await tester.pumpAndSettle();
    await updater.checkAndPrompt(automatic: true);
    expect(binding.calls.where((c) => c.endsWith('-check')).length, 1);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    await updater.checkAndPrompt(automatic: true);
    expect(find.byType(AlertDialog), findsNothing);
    expect(binding.calls.where((c) => c.contains('-install-')), isEmpty);
    unawaited(updater.openUpdate());
    await tester.pumpAndSettle();
    expect(find.text('立即更新'), findsOneWidget);
    expect(binding.calls.where((c) => c.contains('-download-')).length, 1);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
  });

  testWidgets('no update or failed download never offers installation',
      (tester) async {
    await openPage(tester);
    binding.available = false;
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(binding.calls.where((c) => c.contains('-download-')), isEmpty);
    binding.available = true;
    binding.failAction = '-download-';
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请重试'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(binding.calls.where((c) => c.contains('-install-')), isEmpty);
  });

  testWidgets(
      'failed installation can retry the prepared version in the dialog',
      (tester) async {
    await openPage(tester);
    binding.data['downloaded'] = true;
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(binding.calls.where((c) => c.contains('-download-')), isEmpty);
    binding.failAction = '-install-';
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.text('操作失败，请重试')),
        findsOneWidget);
    binding.failAction = null;
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(binding.calls.where((c) => c.endsWith('install-1.5.4')).length, 2);
    globalKey.currentState!.pop();
    await tester.pumpAndSettle();
  });

  test(
      'checks at startup and every six hours while automatic updates are enabled',
      () {
    fakeAsync((time) {
      binding.available = false;
      final updater = RustDeskUpdater();
      updater.initialize();
      updater.initialize();
      time.elapse(const Duration(seconds: 5));
      expect(binding.calls, ['modelscope-update-check']);
      binding.checkOption = 'N';
      time.elapse(const Duration(hours: 6));
      expect(binding.calls.length, 1);
      binding.checkOption = '';
      time.elapse(const Duration(hours: 6));
      expect(binding.calls.length, 2);
    });
  });

  test('a second check does not overlap a pending check', () async {
    binding.pending = Completer<String>();
    final first = rustdeskUpdater.checkAndPrompt();
    await rustdeskUpdater.checkAndPrompt();
    expect(binding.calls, ['modelscope-update-check']);
    binding.pending!.complete(jsonEncode(binding.data));
    await first;
    expect(rustdeskUpdater.busy.value, isFalse);
  });
}
