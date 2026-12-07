import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import 'peer_model.dart';
import 'platform_model.dart';

/// Local option holding the simple layout's "My devices" list.
const kOptionMyDevices = 'my-devices';

/// Local option choosing the desktop home layout: `simple` or empty (classic).
const kOptionUiLayout = 'ui-layout';

RxBool? _simpleLayout;

/// Whether the simple (sidebar + cards) home layout is on. Shared by the
/// settings page and the home page so a switch takes effect at once.
RxBool get simpleLayoutEnabled => _simpleLayout ??=
    (bind.mainGetLocalOption(key: kOptionUiLayout) == 'simple').obs;

Future<void> setSimpleLayout(bool on) async {
  await bind.mainSetLocalOption(key: kOptionUiLayout, value: on ? 'simple' : '');
  simpleLayoutEnabled.value = on;
}

class MyDevice {
  String id;
  String group;
  // Kept here because a peer's own config (and its alias) is dropped until
  // the first successful connection records its platform.
  String alias;
  final String source; // lan, manual, connected, import
  final int addedAt;

  MyDevice(
      {required this.id,
      this.group = '',
      this.alias = '',
      required this.source,
      required this.addedAt});

  factory MyDevice.fromJson(Map<String, dynamic> json) => MyDevice(
      id: json['id'] as String? ?? '',
      group: json['group'] as String? ?? '',
      alias: json['alias'] as String? ?? '',
      source: json['source'] as String? ?? 'manual',
      addedAt: json['addedAt'] as int? ?? 0);

  Map<String, dynamic> toJson() => {
        'id': id,
        'group': group,
        if (alias.isNotEmpty) 'alias': alias,
        'source': source,
        'addedAt': addedAt
      };
}

/// The stored list. Device details (name, saved password, platform) stay in
/// each peer's own config; only membership and grouping live here.
class MyDevicesData {
  List<MyDevice> devices;
  List<String> groups;
  // Removed by the user: never auto-added again.
  Set<String> dismissed;
  // Recent peers already considered for auto-add.
  Set<String> seen;
  bool imported;

  MyDevicesData(
      {List<MyDevice>? devices,
      List<String>? groups,
      Set<String>? dismissed,
      Set<String>? seen,
      this.imported = false})
      : devices = devices ?? [],
        groups = groups ?? [],
        dismissed = dismissed ?? {},
        seen = seen ?? {};

  factory MyDevicesData.decode(String raw) {
    if (raw.isEmpty) return MyDevicesData();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      List<String> strings(String key) =>
          ((json[key] as List?) ?? []).whereType<String>().toList();
      return MyDevicesData(
          devices: ((json['devices'] as List?) ?? [])
              .whereType<Map<String, dynamic>>()
              .map(MyDevice.fromJson)
              .where((d) => d.id.isNotEmpty)
              .toList(),
          groups: strings('groups'),
          dismissed: strings('dismissed').toSet(),
          seen: strings('seen').toSet(),
          imported: json['imported'] == true);
    } catch (e) {
      debugPrint('my devices: bad data $e');
      return MyDevicesData();
    }
  }

  String encode() => jsonEncode({
        'v': 1,
        'devices': devices.map((d) => d.toJson()).toList(),
        'groups': groups,
        'dismissed': dismissed.toList(),
        'seen': seen.toList(),
        'imported': imported,
      });

  bool contains(String id) => devices.any((d) => d.id == id);

  /// Adds [id] unless present; returns whether it was added.
  MyDevice? find(String id) {
    for (final d in devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  bool add(String id, String source,
      {String group = '', String alias = '', int? now}) {
    id = id.trim();
    if (id.isEmpty || contains(id)) return false;
    devices.add(MyDevice(
        id: id,
        group: group,
        alias: alias.trim(),
        source: source,
        addedAt: now ?? DateTime.now().millisecondsSinceEpoch));
    dismissed.remove(id);
    return true;
  }

  void remove(String id) {
    devices.removeWhere((d) => d.id == id);
    dismissed.add(id);
  }

  /// Points an entry at a new ID, e.g. after the other side reinstalled.
  bool replaceId(String oldId, String newId) {
    newId = newId.trim();
    if (newId.isEmpty || newId == oldId || contains(newId)) return false;
    for (final d in devices) {
      if (d.id == oldId) d.id = newId;
    }
    return true;
  }

  void deleteGroup(String name) {
    groups.remove(name);
    for (final d in devices) {
      if (d.group == name) d.group = '';
    }
  }

  void renameGroup(String from, String to) {
    to = to.trim();
    if (to.isEmpty || groups.contains(to)) return;
    final i = groups.indexOf(from);
    if (i < 0) return;
    groups[i] = to;
    for (final d in devices) {
      if (d.group == from) d.group = to;
    }
  }

  /// Recent peers with a remembered password that should join automatically:
  /// not yet listed, not removed by the user, not seen before.
  List<String> autoAddCandidates(List<String> recentWithPassword) => recentWithPassword
      .where((id) => !contains(id) && !dismissed.contains(id) && !seen.contains(id))
      .toList();
}

enum MyDeviceState { lan, online, offline }

/// Status order: seen on the LAN, then online via the ID server, else offline.
MyDeviceState myDeviceState(Peer? peer) {
  if (peer == null) return MyDeviceState.offline;
  if (peer.lanOnline == true) return MyDeviceState.lan;
  if (peer.online || peer.activeRoute != null) return MyDeviceState.online;
  return MyDeviceState.offline;
}

class MyDevicesModel extends ChangeNotifier {
  static const _cbQueryOnlines = 'callback_query_onlines';
  static const _handlerName = 'my_devices';

  MyDevicesData data = MyDevicesData();
  final Set<String> _online = {};
  Timer? _timer;
  bool _started = false;

  void load() {
    data = MyDevicesData.decode(bind.mainGetLocalOption(key: kOptionMyDevices));
    notifyListeners();
  }

  Future<void> save() async {
    await bind.mainSetLocalOption(key: kOptionMyDevices, value: data.encode());
    notifyListeners();
  }

  bool isServerOnline(String id) => _online.contains(id);

  /// Starts online polling while the simple home is shown.
  void start() {
    if (_started) return;
    _started = true;
    load();
    platformFFI.registerEventHandler(_cbQueryOnlines, _handlerName, (evt) async {
      final onlines = (evt['onlines'] as String? ?? '').split(',');
      final offlines = (evt['offlines'] as String? ?? '').split(',');
      var changed = false;
      for (final id in onlines) {
        if (id.isNotEmpty && _online.add(id)) changed = true;
      }
      for (final id in offlines) {
        if (_online.remove(id)) changed = true;
      }
      if (changed) notifyListeners();
    });
    queryOnline();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => queryOnline());
  }

  void stop() {
    if (!_started) return;
    _started = false;
    _timer?.cancel();
    platformFFI.unregisterEventHandler(_cbQueryOnlines, _handlerName);
  }

  void queryOnline([List<String>? ids]) {
    final list = ids ?? data.devices.map((d) => d.id).toList();
    if (list.isNotEmpty) bind.queryOnlines(ids: list);
  }

  Future<bool> add(String id, String source,
      {String group = '', String alias = ''}) async {
    if (!data.add(id, source, group: group, alias: alias)) return false;
    await save();
    queryOnline([id.trim()]);
    return true;
  }

  Future<void> remove(String id, {bool forgetCredentials = false}) async {
    data.remove(id);
    if (forgetCredentials) {
      await bind.mainForgetPassword(id: id);
      await bind.mainRemovePeer(id: id);
    }
    await save();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

final myDevicesModel = MyDevicesModel();
