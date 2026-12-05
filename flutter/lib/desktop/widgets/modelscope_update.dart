import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';

final rustdeskUpdater = RustDeskUpdater();

class RustDeskUpdater {
  final info = <String, dynamic>{}.obs;
  final busy = false.obs;
  Timer? _periodic;
  bool _promptOpen = false;
  String? _promptedVersion;
  int _operation = 0;

  Future<Map<String, dynamic>> _read(String action) async {
    final json = await bind.mainGetCommon(key: 'modelscope-update-$action');
    return jsonDecode(json) as Map<String, dynamic>;
  }

  Future<void> loadStatus() async {
    if (busy.value) return;
    final operation = _operation;
    final data = await _read('status');
    if (operation == _operation && !data.containsKey('error')) {
      info.value = data;
    }
  }

  void initialize() {
    if (_periodic != null) return;
    Future<void> autoCheck() async {
      if (option2bool(kOptionEnableCheckUpdate,
          bind.mainGetLocalOption(key: kOptionEnableCheckUpdate))) {
        await checkAndPrompt(automatic: true);
      }
    }

    Timer(const Duration(seconds: 5), autoCheck);
    _periodic = Timer.periodic(const Duration(hours: 6), (_) => autoCheck());
  }

  Future<bool> _run(String action) async {
    _operation++;
    Timer? poll;
    if (action.startsWith('download-')) {
      poll = Timer.periodic(const Duration(milliseconds: 300), (timer) async {
        final data = await _read('status');
        if (timer.isActive && data['phase'] == 'downloading') info.value = data;
      });
    }
    try {
      final data = await _read(action);
      if (data.containsKey('error')) {
        info['message'] = data['error'];
        info['phase'] = 'error';
        return false;
      }
      info.value = data;
      stateGlobal.updateUrl.value =
          data['available'] == true ? data['source'] as String : '';
      return true;
    } catch (error) {
      info['message'] = '更新失败：$error';
      info['phase'] = 'error';
      return false;
    } finally {
      poll?.cancel();
    }
  }

  Future<void> checkAndPrompt({bool automatic = false}) async {
    if (busy.value || _promptOpen) return;
    busy.value = true;
    info['message'] = '正在检查魔塔更新';
    try {
      if (!await _run('check') || info['available'] != true) return;
      final version = info['latestVersion'] as String;
      if (automatic && _promptedVersion == version) return;
      if (info['downloaded'] != true && !await _run('download-$version')) {
        return;
      }
    } finally {
      busy.value = false;
    }
    await _showPrompt();
  }

  Future<void> openUpdate() async {
    if (busy.value || _promptOpen) return;
    if (info['downloaded'] == true) {
      await _showPrompt();
    } else {
      await checkAndPrompt();
    }
  }

  Future<void> _showPrompt() async {
    final context = globalKey.currentState?.overlay?.context;
    if (context == null) return;
    final version = info['latestVersion'] as String;
    final notes = info['notes'] as String? ?? '';
    _promptedVersion = version;
    _promptOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => Obx(() {
          final installing = busy.value || info['phase'] == 'installing';
          return PopScope(
            canPop: !installing,
            child: AlertDialog(
              title: Text('发现新版本 $version'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('更新包已准备好。点击立即更新将关闭 RUSTDESK2.0，安装完成后自动重新打开。'),
                    if (notes.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(notes),
                    ],
                    if (installing || info['phase'] == 'error') ...[
                      const SizedBox(height: 12),
                      Text(info['message'] as String),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: installing ? null : () => Navigator.pop(context),
                  child: const Text('稍后'),
                ),
                ElevatedButton(
                  onPressed: installing ? null : () => _install(version),
                  child: const Text('立即更新'),
                ),
              ],
            ),
          );
        }),
      );
    } finally {
      _promptOpen = false;
    }
  }

  Future<void> _install(String version) async {
    if (busy.value || info['phase'] == 'installing') return;
    busy.value = true;
    info['message'] = '正在准备安装更新';
    try {
      if (info['phase'] == 'error' && !await _run('download-$version')) return;
      await _run('install-$version');
    } finally {
      busy.value = false;
    }
  }
}

class ModelScopeUpdatePage extends StatefulWidget {
  const ModelScopeUpdatePage({super.key});

  @override
  State<ModelScopeUpdatePage> createState() => _ModelScopeUpdatePageState();
}

class _ModelScopeUpdatePageState extends State<ModelScopeUpdatePage> {
  @override
  void initState() {
    super.initState();
    rustdeskUpdater.loadStatus();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Obx(() {
                  final info = rustdeskUpdater.info;
                  final busy = rustdeskUpdater.busy.value;
                  final available = info['available'] == true;
                  final downloaded = info['downloaded'] == true;
                  final total = (info['totalSize'] as num?)?.toDouble() ?? 0;
                  final received =
                      (info['downloadedSize'] as num?)?.toDouble() ?? 0;
                  final last = info['lastResult'] as Map<String, dynamic>?;
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('RUSTDESK2.0 软件更新',
                            style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 12),
                        const Text('更新源：魔塔 · 稳定版'),
                        const SizedBox(height: 8),
                        Text('当前版本：${info['currentVersion'] ?? '读取中'}'),
                        if ((info['latestVersion'] ?? '').isNotEmpty)
                          Text('最新版本：${info['latestVersion']}'),
                        Text('更新方式：${info['kind'] == 'msi' ? '安装版' : '便携版'}'),
                        const SizedBox(height: 16),
                        Text(info['message'] as String? ?? '尚未检查更新'),
                        if (busy) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                              value: info['phase'] == 'downloading' && total > 0
                                  ? (received / total).clamp(0, 1)
                                  : null),
                          if (total > 0 && info['phase'] == 'downloading')
                            Text(
                                '${(received / 1048576).toStringAsFixed(1)} / ${(total / 1048576).toStringAsFixed(1)} MB'),
                        ],
                        if ((info['notes'] ?? '').isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text('更新说明'),
                          const SizedBox(height: 6),
                          SelectableText(info['notes'] as String),
                        ],
                        if (last != null) ...[
                          const SizedBox(height: 12),
                          Text('上次更新 ${last['version']}：${last['message']}'),
                        ],
                        const SizedBox(height: 20),
                        Wrap(spacing: 10, runSpacing: 10, children: [
                          OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : () => rustdeskUpdater.checkAndPrompt(),
                              child: const Text('检查更新')),
                          if (available)
                            ElevatedButton(
                                onPressed:
                                    busy ? null : rustdeskUpdater.openUpdate,
                                child: Text(downloaded ? '安装更新' : '准备更新')),
                        ]),
                      ]);
                }),
              ),
            ),
          ),
        ),
      );
}
