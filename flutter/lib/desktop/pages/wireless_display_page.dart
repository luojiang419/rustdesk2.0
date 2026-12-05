import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:url_launcher/url_launcher.dart';

/// Lets phones on the LAN (or anywhere, through the ID server) become an extra monitor.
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
  final Set<String> _invited = {};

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

  Future<void> _invite(Map<String, dynamic> phone) async {
    final key = phone['key'] as String;
    final res = await _call('desktop-invite:$key');
    if (!mounted || res.startsWith('error:')) return;
    setState(() => _invited.add(key));
    showToast('已向 ${phone['name']} 发送邀请，请在手机上输入链接码');
    Timer(const Duration(seconds: 15), () {
      if (mounted) setState(() => _invited.remove(key));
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
                final code = _codeCard(theme);
                final phones = _phonesCard(theme);
                return wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 340, child: code),
                          const SizedBox(width: 20),
                          Expanded(child: phones),
                        ],
                      )
                    : Column(children: [code, const SizedBox(height: 20), phones]);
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
              Text('把手机或平板变成这台电脑的扩展屏幕，支持触屏操作。局域网内自动直连，不经过中继。',
                  style: TextStyle(color: theme.hintColor)),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Text(_enabled ? '已开启' : '已关闭',
            style: TextStyle(color: theme.hintColor)),
        const SizedBox(width: 8),
        Switch(
          value: _enabled,
          onChanged: _state.isEmpty || _unavailable.isNotEmpty
              ? null
              : (v) => _call('desktop-set-enabled:${v ? 'Y' : 'N'}'),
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
      child: Text('出错了：$_error', style: TextStyle(color: theme.colorScheme.error)),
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

  Widget _disabledCard(ThemeData theme) {
    return _card(
      theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('开启后：',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          _step(theme, '1', '本机在局域网中可被手机发现，并显示一个一次性链接码。'),
          _step(theme, '2', '手机输入链接码后，电脑上会多出一块与手机分辨率匹配的显示器。'),
          _step(theme, '3', '断开连接后这块显示器自动移除。'),
        ],
      ),
    );
  }

  Widget _step(ThemeData theme, String n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: theme.colorScheme.primary.withOpacity(0.15),
            child: Text(n,
                style: TextStyle(fontSize: 11, color: theme.colorScheme.primary)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }

  String _formatCode(String code) =>
      code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

  String _formatId(String id) {
    final b = StringBuffer();
    for (var i = 0; i < id.length; i++) {
      if (i > 0 && (id.length - i) % 3 == 0) b.write(' ');
      b.write(id[i]);
    }
    return b.toString();
  }

  Widget _codeCard(ThemeData theme) {
    final code = (_state['code'] ?? '') as String;
    final expires = (_state['expires_in'] ?? 0) as int;
    final id = (_state['id'] ?? '') as String;
    final addrs = ((_state['addrs'] ?? []) as List).cast<String>();
    return _card(
      theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('链接码', style: TextStyle(color: theme.hintColor)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  _formatCode(code),
                  style: TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 4,
                    color: theme.colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                tooltip: '复制',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: code.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: code));
                        showToast('已复制链接码');
                      },
              ),
              IconButton(
                tooltip: '换一个',
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: () => _call('desktop-refresh-code'),
              ),
            ],
          ),
          Text(
              '一次有效，${(expires / 60).ceil()} 分钟后自动更换',
              style: TextStyle(color: theme.hintColor, fontSize: 12)),
          const Divider(height: 28),
          _infoRow(theme, '本机 ID', _formatId(id)),
          const SizedBox(height: 6),
          _infoRow(theme, '局域网地址', addrs.isEmpty ? '未检测到' : addrs.join('  ')),
          const SizedBox(height: 14),
          Text(
            '不在同一局域网时，在手机的“无线副屏”页面输入本机 ID 和链接码，'
            '会通过已配置的 ID/中继服务器连接。',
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
              Text('搜索中', style: TextStyle(color: theme.hintColor, fontSize: 12)),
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
                    Text('暂未发现手机',
                        style: TextStyle(color: theme.hintColor)),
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
    final invited = _invited.contains(key);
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
                Text('${w}×$h  ·  ${p['addr']}',
                    style: TextStyle(color: theme.hintColor, fontSize: 12)),
              ],
            ),
          ),
          invited
              ? OutlinedButton.icon(
                  onPressed: () => _invite(p),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('已邀请'),
                )
              : ElevatedButton.icon(
                  onPressed: () => _invite(p),
                  icon: const Icon(Icons.send, size: 16),
                  label: const Text('邀请'),
                ),
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
