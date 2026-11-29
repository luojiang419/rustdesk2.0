import 'package:flutter_hbb/common.dart';
import 'dart:io';
import 'package:flutter_hbb/common/server_profile_file.dart';
import 'package:flutter_hbb/common/server_profile_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('exported file can be imported with all server settings intact',
      () async {
    final profiles = [
      ServerProfileConfig(
        id: 'primary',
        name: '主服务器',
        idServer: 'id.example.test',
        relayServer: 'relay.example.test',
        apiServer: 'https://api.example.test',
        key: 'AbCdR1c1E=',
        enabled: true,
        preferred: true,
      ),
      ServerProfileConfig(
        id: 'backup',
        name: '备用',
        idServer: 'backup.example.test',
        key: 'DifferentKey=',
        enabled: false,
      ),
    ];
    final directory = await Directory.systemTemp.createTemp('server-export-');
    try {
      final file = File('${directory.path}/servers.json');
      await saveServerProfileFile(file.path, exportServerProfiles(profiles));
      final imported = parseServerProfileImport(await file.readAsString());
      expect(imported.map((profile) => profile.toJson()).toList(),
          profiles.map((profile) => profile.toJson()).toList());
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('imports JSON profiles with independent keys and API settings', () {
    final profiles = parseServerProfileImport('''[
      {"idServer":"a.example.test","key":"AbCd=","apiServer":"https://api.example.test","preferred":true},
      {"idServer":"b.example.test","key":"EfGh=","enabled":false}
    ]''');
    expect(profiles.map((profile) => profile.key), ['AbCd=', 'EfGh=']);
    expect(profiles.first.apiServer, 'https://api.example.test');
    expect(profiles.last.enabled, isFalse);
  });

  test('imports an existing RustDesk share code', () {
    final original = ServerConfig(
        idServer: 'id.example.test',
        relayServer: 'relay.example.test',
        apiServer: 'https://api.example.test',
        key: 'AbCdR1c1E=');
    final imported = parseServerProfileImport(original.encode()).single;
    expect(imported.idServer, original.idServer);
    expect(imported.relayServer, original.relayServer);
    expect(imported.apiServer, original.apiServer);
    expect(imported.key, original.key);
  });

  test('imports old host JSON and address/key documents', () {
    expect(
        parseServerProfileImport('{"host":"id.example.test","key":"abc="}')
            .single
            .idServer,
        'id.example.test');
    final profiles = parseServerProfileImport(
        'a.example.test\nkey：AbCd=\n\nb.example.test\nKEY:EfGh=\n');
    expect(profiles.map((profile) => profile.idServer),
        ['a.example.test', 'b.example.test']);
    expect(profiles.map((profile) => profile.key), ['AbCd=', 'EfGh=']);
  });

  test('merges imports without losing existing servers or preferred identity',
      () {
    final current = [
      ServerProfileConfig(
          id: 'existing-a',
          idServer: 'a.example.test',
          key: 'old',
          preferred: true),
      ServerProfileConfig(
          id: 'existing-b', idServer: 'b.example.test', key: 'keep'),
    ];
    final imported = parseServerProfileImport('''[
      {"idServer":"a.example.test/","key":"updated"},
      {"idServer":"c.example.test","key":"new","preferred":true}
    ]''');
    final merged = mergeServerProfileImport(current, imported);
    expect(merged, hasLength(3));
    expect(merged.first.id, 'existing-a');
    expect(merged.first.preferred, isTrue);
    expect(merged.first.key, 'updated');
    expect(merged[1].key, 'keep');
    expect(merged.last.preferred, isFalse);
    expect(current.first.key, 'old');
  });

  test('invalid input is reported instead of producing an empty configuration',
      () {
    for (final text in [
      '',
      '[]',
      '{}',
      '[{"key":"missing-host"}]',
      '[broken'
    ]) {
      expect(() => parseServerProfileImport(text),
          throwsA(isA<FormatException>()));
    }
  });
}
