import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/modelscope_update.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final calls = <String>[];
  Completer<String>? pending;
  bool fail = false;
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
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async {
    calls.add(key);
    if (pending != null && key.endsWith('-check')) return pending!.future;
    if (fail) return jsonEncode({'error': '更新源暂时不可用'});
    if (key.endsWith('-check')) {
      data.addAll({
        'latestVersion': '1.5.4',
        'available': true,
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

  testWidgets('check download and confirmed install keep the selected version',
      (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ModelScopeUpdatePage())));
    await tester.pumpAndSettle();
    expect(find.text('更新源：魔塔 · 稳定版'), findsOneWidget);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('最新版本：1.5.4'), findsOneWidget);
    expect(find.text('配置管理与连接码累计更新'), findsOneWidget);
    await tester.tap(find.text('下载更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安装更新并重启'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(binding.calls.where((c) => c.contains('-install-')), isEmpty);
    await tester.tap(find.text('安装更新并重启'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(
        binding.calls,
        containsAllInOrder([
          'modelscope-update-check',
          'modelscope-update-download-1.5.4',
          'modelscope-update-install-1.5.4',
        ]));
  });

  testWidgets('check failures are visible and do not start an installation',
      (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ModelScopeUpdatePage())));
    await tester.pumpAndSettle();
    binding.fail = true;
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('更新源暂时不可用'), findsOneWidget);
    expect(find.text('安装更新并重启'), findsNothing);
  });

  test('a second check does not overlap a pending check', () async {
    binding.pending = Completer<String>();
    final first = rustdeskUpdater.run('check');
    await rustdeskUpdater.run('check');
    expect(binding.calls, ['modelscope-update-check']);
    binding.pending!.complete(jsonEncode(binding.data));
    await first;
    expect(rustdeskUpdater.busy.value, isFalse);
  });
}
