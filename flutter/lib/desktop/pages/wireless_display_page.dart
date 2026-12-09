import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:url_launcher/url_launcher.dart';

/// Lets phones on the LAN become an extra monitor: discover, click, connect.
/// State lives in Rust (`src/wireless_display.rs`); this page polls it once a second.
class WirelessDisplayPage extends StatefulWidget {
  const WirelessDisplayPage({Key? key}) : super(key: key);

  @override
  State<WirelessDisplayPage> createState() => _WirelessDisplayPageState();
}

class _WirelessDisplayPageState extends State<WirelessDisplayPage>
    with AutomaticKeepAliveClientMixin {
  Timer? _timer;
  Map<String, dynamic> _state = {};
  String? _error;
  final Set<String> _connecting = {};
  bool _preparingUsb = false;

  bool get _enabled => _state['enabled'] == true;
  String get _unavailable => _state['unavailable'] as String? ?? '';

  @override
  void initState() {
    super.initState();
    _call('desktop-start');
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _call('desktop-poll');
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String> _call(String command) async {
    final res = await bind.mainGetCommon(key: 'wireless-display:$command');
    if (!mounted) return res;
    if (res.startsWith('error:')) {
      setState(() => _error = res.substring('error:'.length));
    } else if (res.startsWith('{')) {
      try {
        final state = jsonDecode(res) as Map<String, dynamic>;
        setState(() {
          _state = state;
          _error = null;
        });
      } catch (e) {
        debugPrint('wireless display: bad state $e');
      }
    }
    return res;
  }

  Future<void> _connect(Map<String, dynamic> phone) async {
    final key = phone['key'] as String;
    final res = await _call('desktop-connect:$key');
    if (!mounted || res.startsWith('error:')) return;
    setState(() => _connecting.add(key));
    showToast('正在连接 ${phone['name']}');
    Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _connecting.remove(key));
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(theme),
            const SizedBox(height: 12),
            if (isMacOS && !bind.mainIsCanScreenRecording(prompt: false))
              OutlinedButton(
                onPressed: () {
                  bind.mainIsCanScreenRecording(prompt: true);
                  launchUrl(Uri.parse(
                      'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
                },
                child: const Text('允许 Mac 屏幕录制'),
              ),
            if (isMacOS)
              const Text('可用 Mac 键鼠操作扩展屏。手机触控和键盘操作需要 Mac 的辅助功能权限。')
            else if (_unavailable.isNotEmpty)
              Text(_unavailable)
            else
              const Text('Windows 可连接一台无线副屏，分辨率按驱动支持的模式匹配。'),
            const SizedBox(height: 20),
            if (_error != null) _errorBanner(theme),
            if (_enabled)
              LayoutBuilder(builder: (context, c) {
                final wide = c.maxWidth > 760;
                final info = _infoCard(theme);
                final phones = _phonesCard(theme);
                return wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 340, child: info),
                          const SizedBox(width: 20),
                          Expanded(child: phones),
                        ],
                      )
                    : Column(
                        children: [info, const SizedBox(height: 20), phones]);
              })
            else
              _disabledCard(theme),
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.cast_connected, color: theme.colorScheme.primary),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('无线副屏',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('把手机或平板用作这台电脑的扩展屏，支持局域网、USB 直连和跨网络邀请。',
                  style: TextStyle(color: theme.hintColor)),
            ],
          ),
        ),
        if (_enabled && (isWindows || isMacOS))
          TextButton.icon(
            onPressed: _preparingUsb ? null : _prepareUsb,
            icon: const Icon(Icons.usb),
            label: const Text('USB 直连'),
          ),
        if (_enabled)
          TextButton.icon(
            onPressed: _showNetworkInvite,
            icon: const Icon(Icons.link),
            label: const Text('跨网络邀请'),
          ),
      ],
    );
  }

  Widget _errorBanner(ThemeData theme) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.error.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child:
          Text('出错了：$_error', style: TextStyle(color: theme.colorScheme.error)),
    );
  }

  Widget _card(ThemeData theme, {required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withOpacity(0.4)),
      ),
      child: child,
    );
  }

  Widget _disabledCard(ThemeData theme) => _card(
        theme,
        child: Text(_state.isEmpty ? '正在准备副屏服务…' : '副屏服务暂不可用，请检查后台服务是否运行。'),
      );

  Future<void> _prepareUsb() async {
    setState(() => _preparingUsb = true);
    ServerSocket? listener;
    var controlForwarded = false;
    final androidSdk = Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'];
    final adb = androidSdk == null
        ? 'adb'
        : '$androidSdk/platform-tools/adb${isWindows ? '.exe' : ''}';
    Future<ProcessResult> runAdb(List<String> args) =>
        Process.run(adb, ['-d', 'reverse', ...args]);

    try {
      final mappings = await runAdb(['--list']);
      if (mappings.exitCode != 0) {
        throw StateError('请连接一台 Android 手机并允许 USB 调试');
      }
      const displayPort = 'tcp:21121';
      final hasDisplayMapping = (mappings.stdout as String)
          .split('\n')
          .any((line) => line.trim().endsWith('$displayPort $displayPort'));
      if (!hasDisplayMapping) {
        final video = await runAdb(['--no-rebind', displayPort, displayPort]);
        if (video.exitCode != 0) throw StateError('无法建立 USB 副屏通道');
      }

      listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final control =
          await runAdb(['--no-rebind', 'tcp:21122', 'tcp:${listener.port}']);
      if (control.exitCode != 0) throw StateError('USB 邀请通道已被占用');
      controlForwarded = true;
      showToast('请在手机副屏页面点「USB 直连」');
      final phone = await listener.first.timeout(const Duration(seconds: 45));
      try {
        final invitation = await bind.mainGetCommon(
            key: 'wireless-display:desktop-usb-invite');
        phone.writeln(invitation);
        await phone.flush();
      } finally {
        await phone.close();
      }
    } on ProcessException {
      showToast('找不到 ADB，请安装 Android Platform Tools');
    } on TimeoutException {
      showToast('USB 邀请已超时，请重试');
    } on StateError catch (error) {
      showToast(error.message);
    } on SocketException {
      showToast('USB 邀请通道已断开');
    } finally {
      await listener?.close();
      if (controlForwarded) await runAdb(['--remove', 'tcp:21122']);
      if (mounted) setState(() => _preparingUsb = false);
    }
  }

  Future<void> _showNetworkInvite() async {
    final result =
        await bind.mainGetCommon(key: 'wireless-display:desktop-id-invite');
    if (!mounted) return;
    if (result.startsWith('error:')) {
      showToast(result.substring(6));
      return;
    }
    final invite = jsonDecode(result) as Map<String, dynamic>;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('跨网络副屏邀请'),
        content: SelectableText(
          '电脑 ID：${invite['invitationId']}\n'
          '邀请凭据：${invite['invitationCode']}\n\n'
          '在手机副屏页面选择“按电脑 ID 连接”。凭据 60 秒内有效，仅可使用一次。',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭')),
        ],
      ),
    );
  }

  Widget _infoCard(ThemeData theme) {
    final name = (_state['name'] ?? '') as String;
    final addrs = ((_state['addrs'] ?? []) as List).cast<String>();
    return _card(
      theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.wifi_tethering, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            const Text('正在局域网中广播',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 14),
          _infoRow(theme, '电脑名称', name),
          const SizedBox(height: 6),
          _infoRow(theme, '局域网地址', addrs.isEmpty ? '未检测到' : addrs.join('  ')),
          const Divider(height: 28),
          Text(
            '手机打开 RUSTDESK2.0 的“无线副屏”页面后，在右侧选择手机连接。',
            style: TextStyle(color: theme.hintColor, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 8),
          Text(
            '有线副屏：连接已授权 USB 调试的 Android 手机，点击「USB 直连」。',
            style: TextStyle(color: theme.hintColor, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(ThemeData theme, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
            width: 80,
            child: Text(label, style: TextStyle(color: theme.hintColor))),
        Expanded(child: SelectableText(value)),
      ],
    );
  }

  Widget _phonesCard(ThemeData theme) {
    final phones =
        ((_state['phones'] ?? []) as List).cast<Map<String, dynamic>>();
    return _card(
      theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('附近的手机',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(width: 10),
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                    strokeWidth: 1.5, color: theme.hintColor),
              ),
              const SizedBox(width: 6),
              Text('搜索中',
                  style: TextStyle(color: theme.hintColor, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 12),
          if (phones.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.phone_android,
                        size: 40, color: theme.hintColor.withOpacity(0.5)),
                    const SizedBox(height: 10),
                    Text('暂未发现手机', style: TextStyle(color: theme.hintColor)),
                    const SizedBox(height: 4),
                    Text('在手机上打开 RUSTDESK2.0，进入“无线副屏”页面，并连接同一个局域网',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.hintColor, fontSize: 12)),
                  ],
                ),
              ),
            )
          else
            ...phones.map((p) => _phoneTile(theme, p)),
        ],
      ),
    );
  }

  Widget _phoneTile(ThemeData theme, Map<String, dynamic> p) {
    final key = p['key'] as String;
    final connecting = _connecting.contains(key);
    final w = p['width'] ?? 0;
    final h = p['height'] ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withOpacity(0.04),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.smartphone, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p['name']}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('${w}×$h  ·   ${p['addr']}',
                    style: TextStyle(color: theme.hintColor, fontSize: 12)),
              ],
            ),
          ),
          connecting
              ? OutlinedButton.icon(
                  onPressed: null,
                  icon: const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.5)),
                  label: const Text('连接中'),
                )
              : ElevatedButton.icon(
                  onPressed: () => _connect(p),
                  icon: const Icon(Icons.cast, size: 16),
                  label: const Text('连接'),
                ),
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
