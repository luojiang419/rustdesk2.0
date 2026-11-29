import 'dart:convert';

import '../common.dart';

String exportServerProfiles(List<ServerProfileConfig> profiles) =>
    const JsonEncoder.withIndent('  ')
        .convert(jsonDecode(serverProfilesToJson(profiles)));

List<ServerProfileConfig> parseServerProfileImport(String input) {
  final text = input.trim();
  final List<ServerProfileConfig> profiles;
  if (text.startsWith('[')) {
    profiles = (jsonDecode(text) as List)
        .map((entry) =>
            ServerProfileConfig.fromJson(entry as Map<String, dynamic>))
        .toList();
  } else if (text.startsWith('{')) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    profiles = [
      json.containsKey('idServer')
          ? ServerProfileConfig.fromJson(json)
          : ServerProfileConfig.fromServerConfig(ServerConfig.decode(text))
    ];
  } else if (RegExp(r'^key\s*[:：]', multiLine: true, caseSensitive: false)
      .hasMatch(text)) {
    profiles = [];
    var server = '';
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final key =
          RegExp(r'^key\s*[:：]\s*(.*)$', caseSensitive: false).firstMatch(line);
      if (key != null) {
        profiles.add(ServerProfileConfig(
          idServer: server,
          relayServer: server,
          key: key.group(1),
        ));
        server = '';
      } else {
        server = line;
      }
    }
  } else {
    profiles = [
      ServerProfileConfig.fromServerConfig(ServerConfig.decode(text))
    ];
  }
  if (profiles.isEmpty || profiles.any((profile) => profile.idServer.isEmpty)) {
    throw const FormatException('Invalid server configuration');
  }
  return profiles;
}

List<ServerProfileConfig> mergeServerProfileImport(
    List<ServerProfileConfig> current, List<ServerProfileConfig> imported) {
  final merged = [...current];
  for (final profile in imported) {
    final index = merged.indexWhere((existing) =>
        existing.idServer.trim().replaceFirst(RegExp(r'/+$'), '') ==
        profile.idServer.trim().replaceFirst(RegExp(r'/+$'), ''));
    if (index < 0) {
      merged.add(profile);
    } else {
      merged[index] = ServerProfileConfig(
        id: merged[index].id,
        name: profile.name,
        idServer: profile.idServer,
        relayServer: profile.relayServer,
        apiServer: profile.apiServer,
        key: profile.key,
        enabled: profile.enabled,
        preferred: merged[index].preferred,
      );
    }
  }
  return normalizeServerProfilePreferences(merged);
}
