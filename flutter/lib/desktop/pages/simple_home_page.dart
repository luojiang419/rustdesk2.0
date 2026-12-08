import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/common/widgets/remote_code_field.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/my_devices_model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

enum _Page { assist, devices, favorites, device }

/// The simple home layout: a sidebar with "My devices" and tools, and card
/// panels for helping and controlling. Turned on in Settings › General.
/// [notices] are the classic home's permission, install and update cards.
class SimpleHomeView extends StatefulWidget {
  final Widget notices;
  final String deviceName;
  final VoidCallback onEditDeviceName;

  const SimpleHomeView(
      {Key? key,
      required this.notices,
      required this.deviceName,
      required this.onEditDeviceName})
      : super(key: key);

  @override
  State<SimpleHomeView> createState() => _SimpleHomeViewState();
}

class _SimpleHomeViewState extends State<SimpleHomeView> {
  var _page = _Page.assist;
  String? _selectedDevice;
  final _peerController = TextEditingController();
  final _searchController = TextEditingController();
  String _filter = 'all';
  String _groupFilter = '';
  List<String> _favs = [];
  Timer? _discoverTimer;

  MyDevicesModel get _model => myDevicesModel;

  @override
  void initState() {
    super.initState();
    _model.start();
    _model.addListener(_refresh);
    gFFI.recentPeersModel.addListener(_onRecentChanged);
    gFFI.lanPeersModel.addListener(_refresh);
    gFFI.favoritePeersModel.addListener(_refresh);
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    bind.mainLoadLanPeers();
    bind.mainDiscover();
    _discoverTimer =
        Timer.periodic(const Duration(seconds: 12), (_) => bind.mainDiscover());
    _loadFavs();
    WidgetsBinding.instance.addPostFrameCallback((_) => _importOnce());
  }

  @override
  void dispose() {
    _discoverTimer?.cancel();
    _model.removeListener(_refresh);
    gFFI.recentPeersModel.removeListener(_onRecentChanged);
    gFFI.lanPeersModel.removeListener(_refresh);
    gFFI.favoritePeersModel.removeListener(_refresh);
    _model.stop();
    _peerController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFavs() async {
    final favs = await bind.mainGetFav();
    if (mounted) setState(() => _favs = favs);
  }

  Future<void> _toggleFav(String id) async {
    final favs = (await bind.mainGetFav()).toList();
    if (!favs.remove(id)) favs.add(id);
    await bind.mainStoreFav(favs: favs);
    await bind.mainLoadFavPeers();
    if (mounted) setState(() => _favs = favs);
  }

  Future<List<String>> _recentWithPassword() async {
    final ids = <String>[];
    for (final p in gFFI.recentPeersModel.peers) {
      if (await bind.mainPeerHasPassword(id: p.id)) ids.add(p.id);
    }
    return ids;
  }

  /// First use: offer favorites and remembered recent devices, once.
  Future<void> _importOnce() async {
    if (_model.data.imported || !mounted) return;
    await bind.mainLoadRecentPeers();
    await Future.delayed(const Duration(milliseconds: 600));
    final favs = await bind.mainGetFav();
    final remembered = await _recentWithPassword();
    final candidates = {...favs, ...remembered}.toList();
    final chosen = candidates.isEmpty || !mounted
        ? <String>[]
        : await showDialog<List<String>>(
                context: context,
                builder: (_) => _ImportDialog(
                    ids: candidates, nameOf: (id) => _peerOf(id)?.deviceName ?? id)) ??
            [];
    for (final id in chosen) {
      _model.data.add(id, 'import');
    }
    _model.data.seen.addAll(gFFI.recentPeersModel.peers.map((p) => p.id));
    _model.data.imported = true;
    await _model.save();
    _model.queryOnline();
  }

  /// A device connected with "remember password" joins automatically.
  Future<void> _onRecentChanged() async {
    _refresh();
    // A device added by hand gets its peer config on the first connection;
    // copy the alias given at add time so the classic layout shows it too.
    for (final p in gFFI.recentPeersModel.peers) {
      final alias = _model.data.find(p.id)?.alias ?? '';
      if (alias.isNotEmpty && p.alias.isEmpty) {
        await bind.mainSetPeerAlias(id: p.id, alias: alias);
      }
    }
    if (!_model.data.imported) return;
    final added = <String>[];
    for (final id in _model.data.autoAddCandidates(await _recentWithPassword())) {
      if (_model.data.add(id, 'connected')) added.add(id);
    }
    _model.data.seen.addAll(gFFI.recentPeersModel.peers.map((p) => p.id));
    await _model.save();
    if (added.isNotEmpty) {
      _model.queryOnline(added);
      showToast('已加入我的设备：${added.map((id) => _peerOf(id)?.deviceName ?? id).join('、')}');
    }
  }

  Peer? _peerOf(String id) {
    for (final source in [
      gFFI.recentPeersModel.peers,
      gFFI.favoritePeersModel.peers,
      gFFI.lanPeersModel.peers
    ]) {
      for (final p in source) {
        if (p.id == id || p.lanEndpoint == id) return p;
      }
    }
    return null;
  }

  MyDeviceState _stateOf(String id) {
    final state = myDeviceState(_peerOf(id));
    if (state == MyDeviceState.offline && _model.isServerOnline(id)) {
      return MyDeviceState.online;
    }
    return state;
  }

  String _nameOf(String id) {
    final peer = _peerOf(id);
    if (peer != null && peer.alias.isNotEmpty) return peer.alias;
    final alias = _model.data.find(id)?.alias ?? '';
    if (alias.isNotEmpty) return alias;
    return peer?.deviceName ?? id;
  }

  void _connectTo(String id, {String mode = 'control'}) {
    final peer = _peerOf(id) ?? _bareIdPeer(id);
    switch (mode) {
      case 'file':
        connectInPeerTab(context, peer, PeerTabIndex.recent, isFileTransfer: true);
        break;
      case 'tunnel':
        DesktopTabPage.openTcpTunnel(peer.id);
        break;
      case 'terminal':
        connectInPeerTab(context, peer, PeerTabIndex.recent, isTerminal: true);
        break;
      case 'view':
        connectInPeerTab(context, peer, PeerTabIndex.recent, loginMethod: 'view-only');
        break;
      case 'cast':
        castToPeer(context, peer, PeerTabIndex.recent);
        break;
      default:
        connectInPeerTab(context, peer, PeerTabIndex.recent);
    }
  }

  Peer _bareIdPeer(String id) => Peer(
      id: id,
      hash: '',
      password: '',
      username: '',
      hostname: '',
      platform: '',
      alias: '',
      tags: [],
      forceAlwaysRelay: false,
      rdpPort: '',
      rdpUsername: '',
      loginName: '',
      device_group_name: '',
      note: '');

  void _jumpTab(String key) {
    try {
      Get.find<DesktopTabController>().jumpToByKey(key);
    } catch (e) {
      debugPrint('simple home: no tab $key: $e');
    }
  }

  // ---------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, window) {
      final compact = window.maxWidth < _kCompactWindowWidth;
      return Container(
        color: theme.scaffoldBackgroundColor,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _sidebar(theme, compact: compact),
          VerticalDivider(width: 1, color: theme.dividerColor),
          Expanded(
            child: LayoutBuilder(builder: (context, area) {
              final pad = area.maxWidth < 560 ? 16.0 : 28.0;
              // Past this width the cards only spread out; keep them together.
              final width = math.min(area.maxWidth - pad * 2, _kContentMaxWidth);
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 20, pad, 28),
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      widget.notices,
                      const SizedBox(height: 8),
                      switch (_page) {
                        _Page.assist => _assistPage(theme),
                        _Page.device => _deviceDetails(theme),
                        _Page.devices => _devicesPage(theme, favoritesOnly: false),
                        _Page.favorites => _devicesPage(theme, favoritesOnly: true),
                      },
                    ]),
                  ),
                ),
              );
            }),
          ),
        ]),
      );
    });
  }

  Widget _sidebar(ThemeData theme, {required bool compact}) {
    final devices = _model.data.devices;
    Widget head(String text) => compact
        ? const Divider(height: 17, indent: 8, endIndent: 8)
        : Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
            child: Text(text, style: theme.textTheme.bodySmall));
    Widget item(String label, IconData icon, bool active, VoidCallback onTap) =>
        _NavItem(label: label, icon: icon, active: active, compact: compact, onTap: onTap);
    return Container(
      width: compact ? 60 : 220,
      color: theme.colorScheme.background,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // A narrow window keeps only the icons; the online list needs names.
        if (!compact) ...[
          head('我的设备'),
          for (final d in devices.take(5))
            _NavItem(
                label: _nameOf(d.id),
                dotColor: _stateOf(d.id) == MyDeviceState.offline
                    ? theme.hintColor
                    : _onlineColor(theme),
                active: _page == _Page.device && _selectedDevice == d.id,
                onTap: () => _showDevice(d.id)),
          if (devices.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('暂无设备', style: theme.textTheme.bodySmall)),
        ],
        item('全部设备', Icons.devices_other_outlined, _page == _Page.devices,
            () => setState(() => _page = _Page.devices)),
        head('远程协助'),
        item('开始协助', Icons.support_agent_outlined, _page == _Page.assist,
            () => setState(() => _page = _Page.assist)),
        item('收藏设备', Icons.star_outline_rounded, _page == _Page.favorites,
            () => setState(() => _page = _Page.favorites)),
        head('工具'),
        item('无线副屏', Icons.cast_connected_outlined, false,
            () => _jumpTab(kTabLabelWirelessDisplayPage)),
        item('TCP 隧道', Icons.account_tree_outlined, false,
            () => _jumpTab(kTabLabelTcpTunnelPage)),
        const Spacer(),
        const Divider(height: 1),
        item(translate('Settings'), Icons.settings_outlined, false,
            () => DesktopTabPage.onAddSetting()),
      ]),
    );
  }

  // ---------------------------------------------------------------- assist

  Widget _assistPage(ThemeData theme) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('远程协助', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 16),
      if (!bind.isOutgoingOnly()) _thisDeviceCard(theme),
      if (!bind.isOutgoingOnly()) const SizedBox(height: 16),
      _partnerCard(theme),
    ]);
  }

  Widget _thisDeviceCard(ThemeData theme) {
    final stopped = Get.isRegistered<RxBool>(tag: 'stop-service')
        ? Get.find<RxBool>(tag: 'stop-service')
        : false.obs;
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(builder: (context, model, _) {
        return _Panel(
          title: '本设备',
          trailing: Obx(() => Row(mainAxisSize: MainAxisSize.min, children: [
                Text('允许他人远程协助', style: theme.textTheme.bodyMedium),
                const SizedBox(width: 8),
                Switch(
                    value: !stopped.value,
                    onChanged: bind.isDisableSettings()
                        ? null
                        : (v) => start_service(v)),
              ])),
          child: Obx(() => Opacity(
                opacity: stopped.value ? 0.45 : 1,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('本设备 ID', style: theme.textTheme.bodySmall),
                          const SizedBox(height: 4),
                          SelectableText(
                            model.serverId.text,
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _DeviceNameField(
                        name: widget.deviceName,
                        onEdit: bind.isDisableSettings() ? null : widget.onEditDeviceName,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: RemoteCodeField(
                        code: model.remoteCode,
                        onSave: model.saveRemoteCode,
                        editable: !bind.isDisableSettings(),
                        label: '连接码',
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      style: _secondaryButtonStyle(theme),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      onPressed: () {
                        final code = model.remoteCode;
                        Clipboard.setData(ClipboardData(
                          text: code.isEmpty
                              ? '设备 ID：${model.serverId.text}'
                              : '设备 ID：${model.serverId.text}\n连接码：$code',
                        ));
                        showToast(translate('Copied'));
                      },
                      label: const Text('复制并分享'),
                    ),
                  ],
                ),
              )),
        );
      }),
    );
  }

  Widget _partnerCard(ThemeData theme) {
    final recent = gFFI.recentPeersModel.peers.take(8).toList();
    void go({String mode = 'control'}) {
      final id = _peerController.text.replaceAll(' ', '');
      if (id.isEmpty) {
        showToast('请先输入伙伴的设备 ID');
        return;
      }
      _connectTo(id, mode: mode);
    }

    return _Panel(
      title: '远控伙伴设备',
      subtitle: '输入伙伴设备的 ID，连接时按提示输入对方的连接码',
      trailing: PopupMenuButton<String>(
        tooltip: '更多操作',
        icon: const Icon(Icons.more_horiz, size: 20),
        onSelected: (mode) => go(mode: mode),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'file', child: Text('文件传输')),
          PopupMenuItem(value: 'cast', child: Text('投屏到对方')),
          PopupMenuItem(value: 'tunnel', child: Text('TCP 隧道')),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: _peerController,
              decoration: const InputDecoration(
                labelText: '伙伴的设备 ID',
                hintText: '设备 ID 或 IP',
              ),
              onSubmitted: (_) => go(),
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            style: _primaryButtonStyle(),
            onPressed: go,
            child: const Text('连接'),
          ),
        ]),
        const Divider(height: 32),
        Row(children: [
          Text('最近连接', style: theme.textTheme.titleSmall),
          const Spacer(),
          if (recent.isNotEmpty)
            TextButton(
                onPressed: () async {
                  final ok = await _confirm('清除最近连接？', '会删除这些设备的连接记录和保存的密码，“我的设备”列表不受影响。');
                  if (!ok) return;
                  for (final p in recent) {
                    await bind.mainRemovePeer(id: p.id);
                  }
                  await bind.mainLoadRecentPeers();
                },
                child: const Text('清除记录')),
        ]),
        const SizedBox(height: 8),
        if (recent.isEmpty) Text('还没有连接过的设备', style: theme.textTheme.bodySmall),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final p in recent)
            _RecentChip(
              label: p.deviceName,
              starred: _favs.contains(p.id),
              onStar: () => _toggleFav(p.id),
              onTap: () => setState(() => _peerController.text = p.id),
              onRemove: () async {
                await bind.mainRemovePeer(id: p.id);
                await bind.mainLoadRecentPeers();
              },
            ),
        ]),
      ]),
    );
  }

  // ---------------------------------------------------------------- devices

  Widget _devicesPage(ThemeData theme, {required bool favoritesOnly}) {
    final query = _searchController.text.trim().toLowerCase();
    final devices = _model.data.devices.where((d) {
      if (favoritesOnly && !_favs.contains(d.id)) return false;
      if (_groupFilter.isNotEmpty && d.group != _groupFilter) return false;
      final state = _stateOf(d.id);
      if (_filter == 'online' && state == MyDeviceState.offline) return false;
      if (_filter == 'offline' && state != MyDeviceState.offline) return false;
      if (query.isEmpty) return true;
      final p = _peerOf(d.id);
      return [d.id, _nameOf(d.id), p?.lanIp ?? '', p?.hostname ?? '']
          .any((s) => s.toLowerCase().contains(query));
    }).toList()
      ..sort((a, b) {
        final sa = _stateOf(a.id) == MyDeviceState.offline ? 1 : 0;
        final sb = _stateOf(b.id) == MyDeviceState.offline ? 1 : 0;
        return sa != sb ? sa - sb : _nameOf(a.id).compareTo(_nameOf(b.id));
      });
    final nearby = favoritesOnly
        ? <Peer>[]
        : gFFI.lanPeersModel.peers
            .where((p) => p.lanOnline == true && !_model.data.contains(p.id))
            .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(favoritesOnly ? '收藏设备' : '全部设备',
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const Spacer(),
        if (!favoritesOnly)
          ElevatedButton.icon(
              style: _primaryButtonStyle(),
              onPressed: _addDevice,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加设备')),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 240,
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, size: 18), hintText: '搜索名称、ID 或 IP', isDense: true),
          ),
        ),
        for (final f in const [('all', '全部'), ('online', '在线'), ('offline', '离线')])
          ChoiceChip(
              label: Text(f.$2),
              selected: _filter == f.$1,
              onSelected: (_) => setState(() => _filter = f.$1)),
        DropdownButton<String>(
          value: _groupFilter,
          onChanged: (v) => setState(() => _groupFilter = v ?? ''),
          items: [
            const DropdownMenuItem(value: '', child: Text('所有分组')),
            for (final g in _model.data.groups) DropdownMenuItem(value: g, child: Text(g)),
          ],
        ),
        if (!favoritesOnly)
          TextButton(onPressed: _manageGroups, child: const Text('管理分组')),
      ]),
      if (nearby.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('附近的设备', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final p in nearby)
            ActionChip(
              avatar: const Icon(Icons.add, size: 16),
              label: Text('${p.deviceName} · ${p.lanIp}'),
              onPressed: () async {
                await _model.add(p.id, 'lan');
                showToast('已添加 ${p.deviceName}');
              },
            ),
        ]),
      ],
      const SizedBox(height: 16),
      if (devices.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(
              child: Text(
                  _model.data.devices.isEmpty
                      ? '还没有设备。添加附近的设备，或连接成功并记住密码后会自动加入。'
                      : '没有符合条件的设备',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.hintColor))),
        )
      else
        LayoutBuilder(builder: (context, c) {
          final columns = (c.maxWidth / 300).floor().clamp(1, 4);
          final width = (c.maxWidth - (columns - 1) * 14) / columns;
          return Wrap(spacing: 14, runSpacing: 14, children: [
            for (final d in devices) SizedBox(width: width, child: _deviceCard(theme, d)),
          ]);
        }),
    ]);
  }

  void _showDevice(String id) => setState(() {
        _selectedDevice = id;
        _page = _Page.device;
      });

  Widget _deviceDetails(ThemeData theme) {
    final device = _model.data.find(_selectedDevice ?? '');
    if (device == null) return _devicesPage(theme, favoritesOnly: false);
    final id = device.id;
    final peer = _peerOf(id);
    final state = _stateOf(id);
    final online = state != MyDeviceState.offline;
    final color = online ? _onlineColor(theme) : theme.hintColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Icon(Icons.circle, color: color, size: 10),
          const SizedBox(width: 8),
          Text(online ? '在线' : '离线', style: TextStyle(color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(_nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall),
          ),
          _deviceMenu(device, peer, state),
        ]),
        const SizedBox(height: 16),
        _Panel(
          title: '设备操作',
          subtitle: [peer?.platform ?? '', formatID(id)]
              .where((text) => text.isNotEmpty)
              .join(' · '),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FilledButton.icon(
              onPressed: () => _connectTo(id),
              icon: const Icon(Icons.desktop_windows_outlined),
              label: const Text('进入桌面'),
            ),
            const Divider(height: 32),
            Wrap(spacing: 10, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: () => _connectTo(id, mode: 'file'),
                icon: const Icon(Icons.folder_outlined, size: 18),
                label: const Text('文件传输'),
              ),
              OutlinedButton.icon(
                onPressed: () => _connectTo(id, mode: 'view'),
                icon: const Icon(Icons.visibility_outlined, size: 18),
                label: const Text('观看模式'),
              ),
              OutlinedButton.icon(
                onPressed: () => _connectTo(id, mode: 'terminal'),
                icon: const Icon(Icons.terminal, size: 18),
                label: const Text('终端'),
              ),
              OutlinedButton.icon(
                onPressed: () => _connectTo(id, mode: 'tunnel'),
                icon: const Icon(Icons.compare_arrows, size: 18),
                label: const Text('端口映射'),
              ),
              if (online && peer?.platform != kPeerPlatformAndroid)
                OutlinedButton.icon(
                  onPressed: () => _connectTo(id, mode: 'cast'),
                  icon: const Icon(Icons.cast_rounded, size: 18),
                  label: const Text('投屏'),
                ),
            ]),
          ]),
        ),
      ],
    );
  }

  Widget _deviceCard(ThemeData theme, MyDevice d) {
    final peer = _peerOf(d.id);
    final state = _stateOf(d.id);
    final onlineColor = _onlineColor(theme);
    final (label, color) = switch (state) {
      MyDeviceState.lan => ('局域网 · 在线', onlineColor),
      MyDeviceState.online => (
          switch (peer?.activeRoute) {
            PeerRoute.relay => '中继 · 在线',
            PeerRoute.direct => 'P2P · 在线',
            _ => '在线',
          },
          onlineColor
        ),
      MyDeviceState.offline => ('离线', theme.hintColor),
    };
    final meta = [
      if (peer?.platform.isNotEmpty == true) peer!.platform,
      if (peer?.lanIp.isNotEmpty == true) peer!.lanIp else formatID(d.id),
      if (d.group.isNotEmpty) d.group,
    ].join(' · ');
    return _Panel(
      dense: true,
      title: _nameOf(d.id),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(fontSize: 12, color: color)),
        _deviceMenu(d, peer, state),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(meta, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: ElevatedButton(
                  style: _primaryButtonStyle(),
                  onPressed: () => _connectTo(d.id),
                  child: const Text('远程控制'))),
          const SizedBox(width: 8),
          OutlinedButton(
              style: _secondaryButtonStyle(theme),
              onPressed: () => _connectTo(d.id, mode: 'file'),
              child: const Text('文件')),
          const SizedBox(width: 8),
          if (state != MyDeviceState.offline &&
              peer?.platform != kPeerPlatformAndroid)
            IconButton.outlined(
              tooltip: '投屏到此设备',
              icon: const Icon(Icons.cast_rounded, size: 20),
              onPressed: () => _connectTo(d.id, mode: 'cast'),
            ),
        ]),
      ]),
    );
  }

  Widget _deviceMenu(MyDevice d, Peer? peer, MyDeviceState state) {
    return PopupMenuButton<String>(
      tooltip: '更多',
      icon: const Icon(Icons.more_vert, size: 18),
      onSelected: (v) async {
        switch (v) {
          case 'details':
            _showDevice(d.id);
          case 'tunnel':
            _connectTo(d.id, mode: 'tunnel');
          case 'copy':
            Clipboard.setData(ClipboardData(text: d.id));
            showToast(translate('Copied'));
          case 'wol':
            await bind.mainWol(id: d.id);
            showToast('已发送网络唤醒');
          case 'fav':
            await _toggleFav(d.id);
          case 'rename':
            final name = await _ask('重命名', '备注名', _nameOf(d.id) == d.id ? '' : _nameOf(d.id));
            if (name != null) {
              d.alias = name.trim();
              await _model.save();
              await bind.mainSetPeerAlias(id: d.id, alias: name.trim());
              await bind.mainLoadRecentPeers();
              await bind.mainLoadFavPeers();
            }
          case 'group':
            await _moveToGroup(d);
          case 'forget':
            if (await _confirm('清除保存的密码？', '下次连接 ${_nameOf(d.id)} 时需要重新输入连接码。')) {
              await bind.mainForgetPassword(id: d.id);
              showToast('已清除');
            }
          case 'replace':
            final id = await _ask('更换设备 ID', '新的设备 ID', '');
            if (id != null && _model.data.replaceId(d.id, id)) {
              await _model.save();
              _model.queryOnline([id.trim()]);
            }
          case 'remove':
            await _removeDevice(d);
        }
      },
      itemBuilder: (_) => [
        if (_page != _Page.device)
          const PopupMenuItem(value: 'details', child: Text('设备详情')),
        const PopupMenuItem(value: 'tunnel', child: Text('TCP 隧道')),
        const PopupMenuItem(value: 'copy', child: Text('复制设备 ID')),
        if (state == MyDeviceState.offline)
          const PopupMenuItem(value: 'wol', child: Text('网络唤醒')),
        PopupMenuItem(value: 'fav', child: Text(_favs.contains(d.id) ? '取消收藏' : '收藏')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'rename', child: Text('重命名')),
        const PopupMenuItem(value: 'group', child: Text('移动到分组')),
        const PopupMenuItem(value: 'forget', child: Text('清除保存的密码')),
        const PopupMenuItem(value: 'replace', child: Text('更换设备 ID')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'remove', child: Text('从我的设备移除')),
      ],
    );
  }

  Future<void> _addDevice() async {
    final result = await showDialog<(String, String, String)>(
        context: context, builder: (_) => _AddDeviceDialog(groups: _model.data.groups));
    if (result == null) return;
    final (id, alias, group) = result;
    if (!await _model.add(id, 'manual', group: group, alias: alias)) {
      showToast('该设备已在我的设备中');
      return;
    }
    if (alias.isNotEmpty) await bind.mainSetPeerAlias(id: id, alias: alias);
    await bind.mainLoadRecentPeers();
    showToast('已添加。首次连接时输入对方连接码并勾选“记住密码”，之后可直接连接');
  }

  Future<void> _removeDevice(MyDevice d) async {
    var forget = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('从我的设备移除 ${_nameOf(d.id)}？'),
          content: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: forget,
            onChanged: (v) => setLocal(() => forget = v ?? false),
            title: const Text('同时清除保存的密码和连接记录'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(translate('Cancel'))),
            ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('移除')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _model.remove(d.id, forgetCredentials: forget);
    if (forget) await bind.mainLoadRecentPeers();
  }

  Future<void> _moveToGroup(MyDevice d) async {
    final groups = _model.data.groups;
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(title: const Text('移动到分组'), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(context, ''), child: const Text('未分组')),
        for (final g in groups)
          SimpleDialogOption(onPressed: () => Navigator.pop(context, g), child: Text(g)),
        SimpleDialogOption(
            onPressed: () => Navigator.pop(context, '\u0000new'), child: const Text('＋ 新建分组…')),
      ]),
    );
    if (picked == null) return;
    var group = picked;
    if (picked == '\u0000new') {
      final name = await _ask('新建分组', '分组名称', '');
      if (name == null || name.trim().isEmpty) return;
      group = name.trim();
      if (!groups.contains(group)) groups.add(group);
    }
    d.group = group;
    await _model.save();
  }

  Future<void> _manageGroups() async {
    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setLocal) {
        final groups = _model.data.groups;
        return AlertDialog(
          title: const Text('管理分组'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (groups.isEmpty) const Text('还没有分组，在设备的“更多”菜单里可以新建。'),
              for (final g in groups.toList())
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(g),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: '重命名',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () async {
                          final name = await _ask('重命名分组', '分组名称', g);
                          if (name == null) return;
                          _model.data.renameGroup(g, name);
                          await _model.save();
                          setLocal(() {});
                        }),
                    IconButton(
                        tooltip: '删除',
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          _model.data.deleteGroup(g);
                          if (_groupFilter == g) _groupFilter = '';
                          await _model.save();
                          setLocal(() {});
                        }),
                  ]),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(translate('Close'))),
          ],
        );
      }),
    );
  }

  Future<String?> _ask(String title, String label, String initial) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(translate('Cancel'))),
          ElevatedButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(translate('OK'))),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<bool> _confirm(String title, String content) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(translate('Cancel'))),
            ElevatedButton(onPressed: () => Navigator.pop(context, true), child: Text(translate('OK'))),
          ],
        ),
      ) ==
      true;
}

// ------------------------------------------------------------------ widgets

/// Same online green as the classic device cards, readable in both themes.
Color _onlineColor(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFF83D9B7)
    : const Color(0xFF176548);

class _Panel extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;
  final bool dense;

  const _Panel(
      {required this.title, this.subtitle, this.trailing, required this.child, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor.withValues(alpha: .5)),
      ),
      padding: EdgeInsets.all(dense ? 14 : 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (dense ? theme.textTheme.titleSmall : theme.textTheme.titleMedium)
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (trailing != null) trailing!,
        ]),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: theme.textTheme.bodySmall),
        ],
        SizedBox(height: dense ? 6 : 16),
        child,
      ]),
    );
  }
}

class _NavItem extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? dotColor;
  final bool active;
  final bool compact;
  final VoidCallback onTap;

  const _NavItem(
      {required this.label,
      this.icon,
      this.dotColor,
      required this.active,
      this.compact = false,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = active ? theme.colorScheme.primary : theme.textTheme.bodyMedium?.color;
    final background = active ? theme.colorScheme.primary.withValues(alpha: .1) : Colors.transparent;
    if (compact && icon != null) {
      return Tooltip(
        message: label,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: SizedBox(height: 40, child: Icon(icon, size: 20, color: fg)),
          ),
        ),
      );
    }
    return Material(
      color: active ? theme.colorScheme.primary.withValues(alpha: .1) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            if (dotColor != null)
              Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle))
            else if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RecentChip extends StatelessWidget {
  final String label;
  final bool starred;
  final VoidCallback onStar;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _RecentChip(
      {required this.label,
      required this.starred,
      required this.onStar,
      required this.onTap,
      required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 170,
      decoration: BoxDecoration(
          border: Border.all(color: theme.dividerColor), borderRadius: BorderRadius.circular(6)),
      child: Row(children: [
        IconButton(
            tooltip: starred ? '取消收藏' : '收藏',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: onStar,
            icon: Icon(starred ? Icons.star_rounded : Icons.star_outline_rounded,
                color: starred ? const Color(0xFFDF9C25) : theme.hintColor)),
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
        IconButton(
            tooltip: '移除',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: onRemove,
            icon: Icon(Icons.close, color: theme.hintColor)),
      ]),
    );
  }
}

class _ImportDialog extends StatefulWidget {
  final List<String> ids;
  final String Function(String) nameOf;

  const _ImportDialog({required this.ids, required this.nameOf});

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  late final Set<String> _chosen = widget.ids.toSet();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入到我的设备'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('以下是收藏的设备和记住了密码的最近连接，勾选要加入“我的设备”的：'),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(shrinkWrap: true, children: [
              for (final id in widget.ids)
                CheckboxListTile(
                  dense: true,
                  value: _chosen.contains(id),
                  onChanged: (v) => setState(() => v == true ? _chosen.add(id) : _chosen.remove(id)),
                  title: Text(widget.nameOf(id)),
                  subtitle: Text(id),
                ),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, <String>[]), child: const Text('暂不导入')),
        ElevatedButton(onPressed: () => Navigator.pop(context, _chosen.toList()), child: const Text('导入')),
      ],
    );
  }
}

class _AddDeviceDialog extends StatefulWidget {
  final List<String> groups;

  const _AddDeviceDialog({required this.groups});

  @override
  State<_AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends State<_AddDeviceDialog> {
  final _id = TextEditingController();
  final _alias = TextEditingController();
  String _group = '';
  String _status = '';
  Timer? _check;

  @override
  void initState() {
    super.initState();
    platformFFI.registerEventHandler('callback_query_onlines', 'my_devices_add', (evt) async {
      final id = _id.text.replaceAll(' ', '');
      if (!mounted || id.isEmpty) return;
      final onlines = (evt['onlines'] as String? ?? '').split(',');
      final offlines = (evt['offlines'] as String? ?? '').split(',');
      if (onlines.contains(id)) setState(() => _status = '在线');
      if (offlines.contains(id)) setState(() => _status = '离线，或 ID 不存在');
    });
  }

  @override
  void dispose() {
    _check?.cancel();
    platformFFI.unregisterEventHandler('callback_query_onlines', 'my_devices_add');
    _id.dispose();
    _alias.dispose();
    super.dispose();
  }

  void _onIdChanged(String v) {
    _check?.cancel();
    setState(() => _status = '');
    final id = v.replaceAll(' ', '');
    if (id.length < 6) return;
    _check = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _status = '正在查询…');
      bind.queryOnlines(ids: [id]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = _id.text.replaceAll(' ', '');
    return AlertDialog(
      title: const Text('添加设备'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: _id,
              autofocus: true,
              onChanged: _onIdChanged,
              decoration: InputDecoration(
                  labelText: '设备 ID 或 IP', helperText: _status.isEmpty ? null : '状态：$_status')),
          const SizedBox(height: 8),
          TextField(controller: _alias, decoration: const InputDecoration(labelText: '备注名（可选）')),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _group,
            decoration: const InputDecoration(labelText: '分组'),
            onChanged: (v) => setState(() => _group = v ?? ''),
            items: [
              const DropdownMenuItem(value: '', child: Text('未分组')),
              for (final g in widget.groups) DropdownMenuItem(value: g, child: Text(g)),
            ],
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(translate('Cancel'))),
        ElevatedButton(
            onPressed: id.isEmpty
                ? null
                : () => Navigator.pop(context, (id, _alias.text.trim(), _group)),
            child: const Text('添加')),
      ],
    );
  }
}

/// Looks like the connection code field next to it; a tap opens the device
/// name dialog, which also shows the default name.
class _DeviceNameField extends StatelessWidget {
  final String name;
  final VoidCallback? onEdit;

  const _DeviceNameField({required this.name, this.onEdit});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onEdit,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: translate('Device name'),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          enabled: onEdit != null,
          suffixIcon: onEdit == null
              ? null
              : IconButton(
                  tooltip: translate('Edit'),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: onEdit),
        ),
        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

// Below this window width the sidebar keeps only its icons.
const _kCompactWindowWidth = 760.0;
// Cards stop growing here: a wider window only adds empty space.
const _kContentMaxWidth = 960.0;

// One size for every action button on the simple layout pages.
const _kButtonMinSize = Size(88, 40);
const _kButtonPadding = EdgeInsets.symmetric(horizontal: 18);
final _kButtonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
const _kButtonText = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

ButtonStyle _primaryButtonStyle() => ElevatedButton.styleFrom(
      // The dark theme leaves elevated buttons grey; pin the brand colour.
      backgroundColor: MyTheme.accent,
      foregroundColor: Colors.white,
      minimumSize: _kButtonMinSize,
      padding: _kButtonPadding,
      shape: _kButtonShape,
      textStyle: _kButtonText,
      elevation: 0,
    );

ButtonStyle _secondaryButtonStyle(ThemeData theme) => OutlinedButton.styleFrom(
      minimumSize: _kButtonMinSize,
      padding: _kButtonPadding,
      shape: _kButtonShape,
      textStyle: _kButtonText,
      foregroundColor: theme.colorScheme.primary,
    ).copyWith(
      side: WidgetStateProperty.resolveWith((states) => BorderSide(
          color: states.contains(WidgetState.disabled)
              ? theme.disabledColor
              : theme.colorScheme.primary.withValues(alpha: 0.6))),
    );
