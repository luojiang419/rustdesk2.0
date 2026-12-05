import 'package:get/get.dart';

import '../common.dart' show bool2option, option2bool;
import '../consts.dart';
import 'platform_model.dart';

/// All visible cards for a device share its selection and pending writes.
class PeerRelayPreference {
  static final _peers = <String, PeerRelayPreference>{};

  static PeerRelayPreference forPeer(String id) =>
      _peers.putIfAbsent(id, () => PeerRelayPreference._(id));

  final String id;
  final selected = false.obs;
  late final Future<void> initialized;
  late Future<void> pending;
  bool _saved = false;
  int _revision = 0;

  PeerRelayPreference._(this.id) {
    initialized = _load();
    pending = initialized;
  }

  Future<void> _load() async {
    final value =
        await bind.mainGetPeerOption(id: id, key: kOptionForceAlwaysRelay);
    _saved = option2bool(kOptionForceAlwaysRelay, value);
    if (_revision == 0) selected.value = _saved;
  }

  Future<void> set(bool value) {
    selected.value = value;
    final revision = ++_revision;
    final write = pending.then((_) async {
      await bind.mainSetPeerOption(
          id: id,
          key: kOptionForceAlwaysRelay,
          value: bool2option(kOptionForceAlwaysRelay, value));
      _saved = value;
    });
    pending = write.catchError((Object error) {
      if (_revision == revision) selected.value = _saved;
    });
    return write;
  }
}
