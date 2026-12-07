import 'package:flutter_hbb/models/my_devices_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('add de-duplicates by id and survives encode/decode', () {
    final data = MyDevicesData();
    expect(data.add(' 123456789 ', 'manual', group: '家里', now: 1), isTrue);
    expect(data.add('123456789', 'lan'), isFalse);
    expect(data.add('', 'manual'), isFalse);
    final back = MyDevicesData.decode(data.encode());
    expect(back.devices.single.id, '123456789');
    expect(back.devices.single.group, '家里');
    expect(back.devices.single.source, 'manual');
  });

  test('removed devices are not auto-added again until added by hand', () {
    final data = MyDevicesData()..add('a', 'connected');
    data.remove('a');
    expect(data.contains('a'), isFalse);
    expect(data.autoAddCandidates(['a', 'b']), ['b']);
    data.seen.add('b');
    expect(data.autoAddCandidates(['a', 'b']), isEmpty);
    expect(data.add('a', 'manual'), isTrue);
    expect(data.dismissed.contains('a'), isFalse);
  });

  test('groups rename and delete move their devices', () {
    final data = MyDevicesData(groups: ['家里', '公司'])
      ..add('a', 'manual', group: '家里')
      ..add('b', 'manual', group: '公司');
    data.renameGroup('家里', '家');
    expect(data.groups, ['家', '公司']);
    expect(data.devices.first.group, '家');
    data.renameGroup('家', '公司');
    expect(data.groups, ['家', '公司'], reason: 'no duplicate group names');
    data.deleteGroup('公司');
    expect(data.devices.last.group, '');
  });

  test('replaceId keeps the entry and refuses duplicates', () {
    final data = MyDevicesData()
      ..add('old', 'manual', group: 'g')
      ..add('other', 'manual');
    expect(data.replaceId('old', 'other'), isFalse);
    expect(data.replaceId('old', ' new '), isTrue);
    expect(data.devices.first.id, 'new');
    expect(data.devices.first.group, 'g');
  });

  test('alias given at add time survives encode/decode', () {
    final data = MyDevicesData()..add('a', 'manual', alias: ' Mac mini ');
    final back = MyDevicesData.decode(data.encode());
    expect(back.find('a')?.alias, 'Mac mini');
    expect(back.find('b'), isNull);
  });

  test('broken stored data falls back to an empty list', () {
    expect(MyDevicesData.decode('not json').devices, isEmpty);
    expect(MyDevicesData.decode('').imported, isFalse);
  });
}
