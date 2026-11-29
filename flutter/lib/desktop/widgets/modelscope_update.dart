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

  Future<void> loadStatus() async {
    final data =
        jsonDecode(await bind.mainGetCommon(key: 'modelscope-update-status'))
            as Map<String, dynamic>;
    if (!data.containsKey('error')) info.value = data;
  }

  void initialize() {
    _periodic?.cancel();
    Future<void> autoCheck() async {
      if (option2bool(kOptionEnableCheckUpdate,
          bind.mainGetLocalOption(key: kOptionEnableCheckUpdate))) {
        await run('check');
      }
    }

    Timer(const Duration(seconds: 5), autoCheck);
    _periodic = Timer.periodic(const Duration(hours: 6), (_) => autoCheck());
  }

  Future<void> run(String action) async {
    if (busy.value) return;
    busy.value = true;
    info['message'] = action == 'check' ? '正在检查魔塔更新' : '正在处理更新';
    final poll = action.startsWith('download-')
        ? Timer.periodic(const Duration(milliseconds: 300), (_) => loadStatus())
        : null;
    try {
      final data =
          jsonDecode(await bind.mainGetCommon(key: 'modelscope-update-$action'))
              as Map<String, dynamic>;
      if (data.containsKey('error')) {
        info['message'] = data['error'];
        info['phase'] = 'error';
      } else {
        info.value = data;
        stateGlobal.updateUrl.value =
            data['available'] == true ? data['source'] as String : '';
      }
    } catch (error) {
      info['message'] = '更新失败：$error';
      info['phase'] = 'error';
    } finally {
      poll?.cancel();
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

  Future<void> _install() async {
    final version = rustdeskUpdater.info['latestVersion'];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('安装更新'),
        content: Text('将更新至 $version，完成后自动重新打开 RUSTDESK2.0。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('稍后')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('立即更新')),
        ],
      ),
    );
    if (confirmed == true) await rustdeskUpdater.run('install-$version');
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
                                  : () => rustdeskUpdater.run('check'),
                              child: const Text('检查更新')),
                          if (available && !downloaded)
                            ElevatedButton(
                                onPressed: busy
                                    ? null
                                    : () => rustdeskUpdater.run(
                                        'download-${info['latestVersion']}'),
                                child: const Text('下载更新')),
                          if (available && downloaded)
                            ElevatedButton(
                                onPressed: busy ? null : _install,
                                child: const Text('安装更新并重启')),
                        ]),
                      ]);
                }),
              ),
            ),
          ),
        ),
      );
}
