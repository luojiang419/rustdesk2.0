import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';

import 'remote_page.dart';

/// Turns this phone into a wireless display for a computer on the same LAN:
/// it is announced on the LAN and lists computers that offer wireless display.
/// Tapping a computer, or the computer choosing this phone, connects at once;
/// the computer's invitation carries a one-time token used as the password.
class WirelessDisplayReceiverPage extends StatefulWidget {
  const WirelessDisplayReceiverPage({Key? key}) : super(key: key);

  @override
  State<WirelessDisplayReceiverPage> createState() =>
      _WirelessDisplayReceiverPageState();
}

class _WirelessDisplayReceiverPageState
    extends State<WirelessDisplayReceiverPage> {
  Timer? _timer;
  Timer? _requestTimeout;
  List<Map<String, dynamic>> _desktops = [];
  String _deviceName = '';
  String? _error;
  // Desktop the user tapped and is waiting for an invitation from.
  String? _requesting;
  // True while a display session is open, so further invitations are ignored.
  bool _inSession = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _requestTimeout?.cancel();
    bind.mainGetCommon(key: 'wireless-display:receiver-stop');
    super.dispose();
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
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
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
      if (invite is Map<String, dynamic> && !_inSession) {
        _open(invite['id'] as String, invite['token'] as String);
      }
    } catch (e) {
      debugPrint('wireless display: bad state $e');
    }
  }

  /// Asks the computer to invite this phone; the invitation arrives via poll.
  Future<void> _request(String id, String name) async {
    if (_inSession || _requesting != null) return;
    final res =
        await bind.mainGetCommon(key: 'wireless-display:receiver-request:$id');
    if (!mounted) return;
    if (res.startsWith('error:')) {
      showToast(res.substring('error:'.length));
      return;
    }
    setState(() => _requesting = id);
    _requestTimeout?.cancel();
    _requestTimeout = Timer(const Duration(seconds: 8), () {
      if (!mounted || _requesting != id) return;
      setState(() => _requesting = null);
      showToast('$name 没有响应，请确认电脑已开启无线副屏');
    });
  }

  Future<void> _open(String id, String token) async {
    _inSession = true;
    _requestTimeout?.cancel();
    setState(() => _requesting = null);
    stateGlobal.isInMainPage = false;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RemotePage(id: id, password: token, wirelessDisplay: true),
      ),
    );
    stateGlobal.isInMainPage = true;
    _inSession = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (w, h) = _screenPixels();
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
          _sectionTitle(theme, '局域网中的电脑'),
          if (_desktops.isEmpty)
            _emptyHint(theme,
                '未发现开启了无线副屏的电脑。请在电脑上打开 RUSTDESK2.0 的“无线副屏”页面并开启，且与手机连接同一个局域网。')
          else
            ..._desktops.map((d) => _desktopTile(theme, d)),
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
                Text('点下方的电脑即可连接；保持本页打开，电脑端也能直接连接本机',
                    style: TextStyle(color: theme.hintColor, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        SizedBox(
          width: 12,
          height: 12,
          child:
              CircularProgressIndicator(strokeWidth: 1.5, color: theme.hintColor),
        ),
      ]),
    );
  }

  Widget _emptyHint(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(text, style: TextStyle(color: theme.hintColor, fontSize: 13)),
    );
  }

  Widget _desktopTile(ThemeData theme, Map<String, dynamic> d) {
    final id = d['id'] as String;
    final name = (d['name'] ?? id) as String;
    final addrs = ((d['addrs'] ?? []) as List).cast<String>();
    final requesting = _requesting == id;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(Icons.computer, color: theme.colorScheme.primary),
        title: Text(name),
        subtitle: Text(addrs.isNotEmpty ? addrs.first : ''),
        trailing: requesting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('连接'),
        onTap: () => _request(id, name),
      ),
    );
  }
}
