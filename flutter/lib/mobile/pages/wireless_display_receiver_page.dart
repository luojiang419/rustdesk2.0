import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';

import 'remote_page.dart';

const _kRecentOption = 'wireless-display-recent';

/// Turns this phone into a wireless display: it is announced on the LAN, lists
/// computers that offer wireless display and accepts their invitations. The
/// link code shown on the computer is used as the connection password.
class WirelessDisplayReceiverPage extends StatefulWidget {
  const WirelessDisplayReceiverPage({Key? key}) : super(key: key);

  @override
  State<WirelessDisplayReceiverPage> createState() =>
      _WirelessDisplayReceiverPageState();
}

class _WirelessDisplayReceiverPageState
    extends State<WirelessDisplayReceiverPage> {
  Timer? _timer;
  List<Map<String, dynamic>> _desktops = [];
  List<Map<String, dynamic>> _recent = [];
  String _deviceName = '';
  String? _error;
  bool _dialogOpen = false;
  final _idController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadRecent();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _idController.dispose();
    bind.mainGetCommon(key: 'wireless-display:receiver-stop');
    super.dispose();
  }

  void _loadRecent() {
    try {
      final raw = bind.mainGetLocalOption(key: _kRecentOption);
      if (raw.isNotEmpty) {
        _recent = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      }
    } catch (_) {
      _recent = [];
    }
  }

  void _saveRecent(String id, String name) {
    _recent.removeWhere((e) => e['id'] == id);
    _recent.insert(0, {'id': id, 'name': name});
    if (_recent.length > 5) _recent = _recent.sublist(0, 5);
    bind.mainSetLocalOption(key: _kRecentOption, value: jsonEncode(_recent));
  }

  /// Physical pixels in landscape, the orientation used while acting as a display.
  (int, int) _screenPixels() {
    final mq = MediaQuery.of(context);
    final w = (mq.size.width * mq.devicePixelRatio).round();
    final h = (mq.size.height * mq.devicePixelRatio).round();
    return (max(w, h), min(w, h));
  }

  Future<void> _start() async {
    var name = 'Phone';
    try {
      final info = DeviceInfoPlugin();
      if (isAndroid) {
        final a = await info.androidInfo;
        name = '${a.brand} ${a.model}';
      } else if (isIOS) {
        final i = await info.iosInfo;
        name = i.name;
      }
    } catch (e) {
      debugPrint('wireless display: device info failed: $e');
    }
    if (!mounted) return;
    final (w, h) = _screenPixels();
    setState(() => _deviceName = name);
    final args = jsonEncode({'name': name, 'width': w, 'height': h});
    final res =
        await bind.mainGetCommon(key: 'wireless-display:receiver-start:$args');
    _apply(res);
    if (!mounted || res.startsWith('error:')) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final res = await bind.mainGetCommon(key: 'wireless-display:receiver-poll');
      _apply(res);
    });
  }

  void _apply(String res) {
    if (!mounted) return;
    if (res.startsWith('error:')) {
      setState(() => _error = res.substring('error:'.length));
      return;
    }
    if (!res.startsWith('{')) return;
    try {
      final state = jsonDecode(res) as Map<String, dynamic>;
      setState(() {
        _error = null;
        _desktops =
            ((state['desktops'] ?? []) as List).cast<Map<String, dynamic>>();
      });
      final invite = state['invite'];
      if (invite is Map<String, dynamic> && !_dialogOpen) {
        _askCode(invite['id'] as String, invite['name'] as String,
            invited: true);
      }
    } catch (e) {
      debugPrint('wireless display: bad state $e');
    }
  }

  Future<void> _askCode(String id, String name, {bool invited = false}) async {
    _dialogOpen = true;
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) {
        void submit() {
          final v = controller.text.replaceAll(' ', '');
          if (v.isNotEmpty) Navigator.of(context).pop(v);
        }

        return AlertDialog(
          title: Text(invited ? '$name 邀请你作为副屏' : '连接到 $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('请输入电脑“无线副屏”页面上显示的链接码',
                  style: TextStyle(color: Theme.of(context).hintColor)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(hintText: '000000'),
                onSubmitted: (_) => submit(),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消')),
            ElevatedButton(onPressed: submit, child: const Text('连接')),
          ],
        );
      },
    );
    _dialogOpen = false;
    if (code == null || !mounted) return;
    await _connect(id, name, code);
  }

  Future<void> _connect(String id, String name, String code) async {
    // Dials the LAN address first when this computer was discovered.
    await bind.mainGetCommon(key: 'wireless-display:receiver-prepare:$id');
    _saveRecent(id, name);
    if (!mounted) return;
    stateGlobal.isInMainPage = false;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RemotePage(id: id, password: code, wirelessDisplay: true),
      ),
    );
    stateGlobal.isInMainPage = true;
    if (mounted) setState(_loadRecent);
  }

  void _connectById() {
    final id = _idController.text.replaceAll(' ', '');
    if (id.isEmpty) return;
    final known = _recent.firstWhere((e) => e['id'] == id,
        orElse: () => {'name': id});
    _askCode(id, known['name'] as String);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (w, h) = _screenPixels();
    final lanIds = _desktops.map((d) => d['id']).toSet();
    final recent = _recent.where((r) => !lanIds.contains(r['id'])).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('无线副屏')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _statusCard(theme, w, h),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('出错了：$_error',
                  style: TextStyle(color: theme.colorScheme.error)),
            ),
          const SizedBox(height: 20),
          _sectionTitle(theme, '局域网中的电脑', searching: true),
          if (_desktops.isEmpty)
            _emptyHint(theme,
                '未发现开启了无线副屏的电脑。请在电脑上打开 RUSTDESK2.0 的“无线副屏”页面并开启，且与手机连接同一个局域网。')
          else
            ..._desktops.map((d) => _desktopTile(theme, d, lan: true)),
          if (recent.isNotEmpty) ...[
            const SizedBox(height: 20),
            _sectionTitle(theme, '最近连接（通过服务器）'),
            ...recent.map((d) => _desktopTile(theme, d, lan: false)),
          ],
          const SizedBox(height: 20),
          _sectionTitle(theme, '不在同一局域网'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _idController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: '电脑 ID', hintText: '电脑“无线副屏”页面上的本机 ID'),
                  onSubmitted: (_) => _connectById(),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                  onPressed: _connectById, child: const Text('下一步')),
            ],
          ),
          const SizedBox(height: 8),
          Text('将通过已配置的 ID/中继服务器连接，优先点对点直连。',
              style: TextStyle(color: theme.hintColor, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _statusCard(ThemeData theme, int w, int h) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.cast_connected, size: 36, color: theme.colorScheme.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('本机可作为副屏',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('$_deviceName  ·  $w×$h',
                    style: TextStyle(color: theme.hintColor, fontSize: 12)),
                const SizedBox(height: 4),
                Text('保持本页打开，电脑端即可发现并邀请本机',
                    style: TextStyle(color: theme.hintColor, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String text, {bool searching = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (searching) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
                strokeWidth: 1.5, color: theme.hintColor),
          ),
        ],
      ]),
    );
  }

  Widget _emptyHint(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(text, style: TextStyle(color: theme.hintColor, fontSize: 13)),
    );
  }

  Widget _desktopTile(ThemeData theme, Map<String, dynamic> d,
      {required bool lan}) {
    final id = d['id'] as String;
    final name = (d['name'] ?? id) as String;
    final addrs = ((d['addrs'] ?? []) as List).cast<String>();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(lan ? Icons.computer : Icons.cloud_outlined,
            color: theme.colorScheme.primary),
        title: Text(name),
        subtitle: Text(lan
            ? 'ID $id  ·  ${addrs.isNotEmpty ? addrs.first : ''}  ·  局域网直连'
            : 'ID $id'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _askCode(id, name),
      ),
    );
  }
}
