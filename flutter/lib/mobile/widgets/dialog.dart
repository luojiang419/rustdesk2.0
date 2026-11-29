import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/server_profile_file.dart';
import 'package:flutter_hbb/common/server_profile_import.dart';
import 'package:flutter_hbb/common/widgets/api_server_warning.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../models/platform_model.dart';

void _showSuccess() {
  showToast(translate("Successful"));
}

void setTemporaryPasswordLengthDialog(
    OverlayDialogManager dialogManager) async {
  List<String> lengths = ['6', '8', '10'];
  String length = await bind.mainGetOption(key: "temporary-password-length");
  var index = lengths.indexOf(length);
  if (index < 0) index = 0;
  length = lengths[index];
  dialogManager.show((setState, close, context) {
    setLength(newValue) {
      final oldValue = length;
      if (oldValue == newValue) return;
      setState(() {
        length = newValue;
      });
      bind.mainSetOption(key: "temporary-password-length", value: newValue);
      bind.mainUpdateTemporaryPassword();
      Future.delayed(Duration(milliseconds: 200), () {
        close();
        _showSuccess();
      });
    }

    return CustomAlertDialog(
      title: Text(translate("Set one-time password length")),
      content: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: lengths
              .map(
                (value) => Row(
                  children: [
                    Text(value),
                    Radio(
                        value: value, groupValue: length, onChanged: setLength),
                  ],
                ),
              )
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}

void showServerSettings(
  OverlayDialogManager dialogManager,
  void Function(VoidCallback) setState,
) async {
  var profiles = <ServerProfileConfig>[];
  var latencies = <String, ServerProfileLatency>{};
  var isLoading = true;
  var isTesting = false;
  var loadError = '';
  var started = false;

  Future<void> refresh(
    StateSetter dialogSetState,
  ) async {
    dialogSetState(() {
      isLoading = true;
      loadError = '';
    });
    try {
      final loaded = await loadServerProfiles();
      final tested = await testServerProfiles(loaded);
      dialogSetState(() {
        profiles = loaded;
        latencies = tested;
      });
    } catch (e) {
      dialogSetState(() {
        loadError = e.toString();
      });
    } finally {
      dialogSetState(() {
        isLoading = false;
        isTesting = false;
      });
    }
  }

  Future<void> saveAndRefresh(
    StateSetter dialogSetState,
    List<ServerProfileConfig> nextProfiles,
  ) async {
    dialogSetState(() {
      isLoading = true;
      loadError = '';
    });
    try {
      final saved = await saveServerProfiles(nextProfiles);
      final tested = await testServerProfiles(saved);
      dialogSetState(() {
        profiles = saved;
        latencies = tested;
      });
      setState(() {});
    } catch (e) {
      dialogSetState(() {
        loadError = e.toString();
      });
      rethrow;
    } finally {
      dialogSetState(() {
        isLoading = false;
      });
    }
  }

  dialogManager.show((dialogSetState, close, context) {
    if (!started) {
      started = true;
      Future.microtask(() => refresh(dialogSetState));
    }

    Future<void> retest() async {
      dialogSetState(() {
        isTesting = true;
        loadError = '';
      });
      try {
        final tested = await testServerProfiles(profiles);
        dialogSetState(() {
          latencies = tested;
        });
      } catch (e) {
        dialogSetState(() {
          loadError = e.toString();
        });
      } finally {
        dialogSetState(() {
          isTesting = false;
        });
      }
    }

    Future<void> openEditor({ServerProfileConfig? profile, int? index}) async {
      await _showServerProfileEditor(
        dialogManager: dialogManager,
        profiles: profiles,
        profile: profile,
        index: index,
        onProfilesSaved: (nextProfiles) async {
          await saveAndRefresh(dialogSetState, nextProfiles);
        },
      );
    }

    Future<void> setPreferred(int index) async {
      if (index < 0 || index >= profiles.length || !profiles[index].enabled) {
        return;
      }
      final nextProfiles = [
        for (var i = 0; i < profiles.length; i++)
          ServerProfileConfig(
            id: profiles[i].id,
            name: profiles[i].name,
            idServer: profiles[i].idServer,
            relayServer: profiles[i].relayServer,
            apiServer: profiles[i].apiServer,
            key: profiles[i].key,
            enabled: profiles[i].enabled,
            preferred: i == index,
          )
      ];
      await saveAndRefresh(dialogSetState, nextProfiles);
    }

    Widget content;
    if (isLoading && profiles.isEmpty) {
      content = const SizedBox(
        height: 180,
        child: Center(child: CircularProgressIndicator()),
      );
    } else {
      content = SizedBox(
        width: isDesktop || isWebDesktop ? 620 : double.maxFinite,
        height: math.min(MediaQuery.of(context).size.height * 0.6,
            isDesktop || isWebDesktop ? 460.0 : 420.0),
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(bottom: loadError.isEmpty ? 0 : 48),
              child: profiles.isEmpty
                  ? Center(child: Text(translate('No data')))
                  : ListView.separated(
                      itemCount: profiles.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final profile = profiles[index];
                        final latency = latencies[profile.id];
                        return _serverProfileCard(
                          profile: profile,
                          latency: latency,
                          onEdit: () =>
                              openEditor(profile: profile, index: index),
                          onSetPreferred: () => setPreferred(index),
                        );
                      },
                    ),
            ),
            if (loadError.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: Text(
                  loadError,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.red),
                ),
              ),
          ],
        ),
      );
    }

    return CustomAlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(translate('ID/Relay Server'))),
          Tooltip(
            message: translate('Refresh'),
            child: IconButton(
              icon: isTesting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              onPressed: isTesting || isLoading ? null : retest,
            ),
          ),
        ],
      ),
      content: content,
      contentBoxConstraints: const BoxConstraints(maxWidth: 680),
      actions: [
        dialogButton('Add', onPressed: isLoading ? null : () => openEditor()),
        dialogButton('Import server config',
            isOutline: true,
            onPressed: isLoading
                ? null
                : () => _showServerProfilesImport(
                      dialogManager,
                      (imported) => saveAndRefresh(dialogSetState,
                          mergeServerProfileImport(profiles, imported)),
                    )),
        dialogButton('Export',
            isOutline: true,
            onPressed: isLoading
                ? null
                : () => _showServerProfilesExport(dialogManager, profiles)),
        dialogButton('Close', onPressed: close),
      ],
    );
  });
}

Future<void> _showServerProfilesExport(OverlayDialogManager dialogManager,
    List<ServerProfileConfig> profiles) async {
  final contents = exportServerProfiles(profiles);
  final controller = TextEditingController(text: contents);
  var status = '';
  try {
    await dialogManager.show((setState, close, context) {
      return CustomAlertDialog(
        title: Text('${translate('Export')} — ${translate('ID/Relay Server')}'),
        content: SizedBox(
          width: 620,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: controller,
                readOnly: true,
                minLines: 4,
                maxLines: 8),
            if (status.isNotEmpty) Text(status),
          ]),
        ),
        actions: [
          dialogButton('Copy to clipboard', onPressed: () async {
            await Clipboard.setData(ClipboardData(text: contents));
            setState(() => status = translate('Copied'));
          }),
          if (isDesktop || isWeb)
            dialogButton('Save', onPressed: () async {
              try {
                final filename = '$appName-server-config.json';
                final path = isWeb
                    ? filename
                    : await FilePicker.platform.saveFile(
                        fileName: filename,
                        type: FileType.custom,
                        allowedExtensions: ['json'],
                      );
                if (path == null) return;
                await saveServerProfileFile(path, contents);
                setState(() => status = translate('Successful'));
              } catch (_) {
                setState(() => status = translate('Failed'));
              }
            }),
          dialogButton('Close', onPressed: close, isOutline: true),
        ],
      );
    });
  } finally {
    controller.dispose();
  }
}

Future<void> _showServerProfilesImport(
  OverlayDialogManager dialogManager,
  Future<void> Function(List<ServerProfileConfig>) onImported,
) async {
  final controller = TextEditingController();
  var error = '';
  var importing = false;
  try {
    await dialogManager.show((setState, close, context) {
      Future<void> pickFile() async {
        try {
          final selected = await FilePicker.platform.pickFiles(
            type: FileType.custom,
            allowedExtensions: ['json', 'txt', 'md'],
            withData: true,
          );
          if (selected == null) return;
          controller.text = utf8.decode(selected.files.single.bytes!);
          setState(() => error = '');
        } catch (_) {
          setState(() => error = translate('Invalid server configuration'));
        }
      }

      return CustomAlertDialog(
        title: Text(translate('Import server config')),
        content: SizedBox(
          width: 620,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                minLines: 4,
                maxLines: 8,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: 'JSON / RustDesk 分享码 / 服务器地址 + key',
                  errorText: error.isEmpty ? null : error,
                ),
              ),
              Row(children: [
                TextButton.icon(
                  onPressed: importing ? null : pickFile,
                  icon: const Icon(Icons.folder_open),
                  label: Text(translate('Open')),
                ),
                TextButton.icon(
                  onPressed: importing
                      ? null
                      : () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          controller.text = data?.text ?? '';
                        },
                  icon: const Icon(Icons.content_paste),
                  label: Text(translate('Paste')),
                ),
              ]),
            ],
          ),
        ),
        actions: [
          dialogButton('Cancel',
              isOutline: true, onPressed: importing ? null : close),
          dialogButton('Import server config',
              onPressed: importing
                  ? null
                  : () async {
                      setState(() {
                        importing = true;
                        error = '';
                      });
                      try {
                        await onImported(
                            parseServerProfileImport(controller.text));
                        close();
                      } catch (_) {
                        setState(() {
                          importing = false;
                          error = translate('Invalid server configuration');
                        });
                      }
                    }),
        ],
      );
    });
  } finally {
    controller.dispose();
  }
}

void showServerSettingsWithValue(
  ServerConfig serverConfig,
  OverlayDialogManager dialogManager,
  void Function(VoidCallback)? upSetState,
) async {
  final profiles = await loadServerProfiles();
  await _showServerProfileEditor(
    dialogManager: dialogManager,
    profiles: profiles,
    profile: ServerProfileConfig.fromServerConfig(serverConfig),
    onProfilesSaved: (nextProfiles) async {
      await saveServerProfiles(nextProfiles);
      upSetState?.call(() {});
    },
  );
}

Widget _serverProfileCard({
  required ServerProfileConfig profile,
  required ServerProfileLatency? latency,
  required VoidCallback onEdit,
  required VoidCallback onSetPreferred,
}) {
  final status = _serverProfileStatus(profile, latency);
  final relayStatus = _serverProfileRelayStatus(profile, latency);
  final relay = profile.relayServer.isEmpty ? '-' : profile.relayServer;
  final api = profile.apiServer.isEmpty ? '-' : profile.apiServer;
  final isPreferred = profile.enabled && profile.preferred;
  const preferredColor = Color(0xFFFFB300);
  return _PreferredGlow(
    active: isPreferred,
    builder: (context, glow) {
      final borderColor = isPreferred
          ? Color.lerp(
              preferredColor.withOpacity(0.45),
              preferredColor,
              glow,
            )!
          : Colors.grey.withOpacity(0.35);
      return GestureDetector(
        onDoubleTap: onEdit,
        child: Card(
          margin: EdgeInsets.zero,
          elevation: isPreferred ? 1 : 0,
          shadowColor: preferredColor.withOpacity(0.18 + glow * 0.18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: borderColor),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  profile.enabled ? Icons.dns_outlined : Icons.block_outlined,
                  color: profile.enabled ? MyTheme.accent : Colors.grey,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              profile.name.isEmpty
                                  ? profile.idServer
                                  : profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (isPreferred) ...[
                            const SizedBox(width: 8),
                            _serverProfileStatusChip(
                              (
                                text: translate('Selected'),
                                color: preferredColor
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          _serverProfileStatusChip(status),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        profile.idServer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${translate('Relay Server')}: $relay',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.grey[700]),
                            ),
                          ),
                          if (relayStatus != null) ...[
                            const SizedBox(width: 8),
                            _serverProfileStatusChip(relayStatus),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${translate('API Server')}: $api',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.grey[700]),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: translate(isPreferred ? 'Selected' : 'Default'),
                      icon: Icon(
                        isPreferred ? Icons.star : Icons.star_border,
                        color: isPreferred ? preferredColor : Colors.grey,
                      ),
                      onPressed: profile.enabled ? onSetPreferred : null,
                    ),
                    IconButton(
                      tooltip: translate('Edit'),
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: onEdit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _PreferredGlow extends StatefulWidget {
  final bool active;
  final Widget Function(BuildContext context, double glow) builder;

  const _PreferredGlow({
    required this.active,
    required this.builder,
  });

  @override
  State<_PreferredGlow> createState() => _PreferredGlowState();
}

class _PreferredGlowState extends State<_PreferredGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PreferredGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (widget.active) {
      _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final glow =
            widget.active ? Curves.easeInOut.transform(_controller.value) : 0.0;
        return widget.builder(context, glow);
      },
    );
  }
}

({String text, Color color}) _serverProfileStatus(
  ServerProfileConfig profile,
  ServerProfileLatency? latency,
) {
  if (!profile.enabled) {
    return (text: translate('Disabled'), color: Colors.grey);
  }
  if (latency == null) {
    return (text: translate('Testing'), color: Colors.grey);
  }
  if (latency.latencyMs >= 0) {
    final color = latency.latencyMs > 300 ? Colors.orange : Colors.green;
    return (text: '${latency.latencyMs} ms', color: color);
  }
  return (text: translate('Offline'), color: Colors.red);
}

({String text, Color color})? _serverProfileRelayStatus(
  ServerProfileConfig profile,
  ServerProfileLatency? latency,
) {
  if (!profile.enabled || profile.relayServer.isEmpty) {
    return null;
  }
  if (latency == null) {
    return (text: translate('Testing'), color: Colors.grey);
  }
  if (latency.relayLatencyMs >= 0) {
    final color = latency.relayLatencyMs > 300 ? Colors.orange : Colors.green;
    return (text: '${latency.relayLatencyMs} ms', color: color);
  }
  return (text: translate('Offline'), color: Colors.red);
}

Widget _serverProfileStatusChip(({String text, Color color}) status) {
  return Container(
    constraints: const BoxConstraints(minWidth: 64),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: status.color.withOpacity(0.12),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: status.color.withOpacity(0.35)),
    ),
    child: Text(
      status.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(color: status.color, fontSize: 12),
    ),
  );
}

Future<void> _showServerProfileEditor({
  required OverlayDialogManager dialogManager,
  required List<ServerProfileConfig> profiles,
  required Future<void> Function(List<ServerProfileConfig>) onProfilesSaved,
  ServerProfileConfig? profile,
  int? index,
}) async {
  var isInProgress = false;
  final editing = index != null && index >= 0 && index < profiles.length;
  final current = profile == null
      ? ServerProfileConfig()
      : ServerProfileConfig(
          id: profile.id,
          name: profile.name,
          idServer: profile.idServer,
          relayServer: profile.relayServer,
          apiServer: profile.apiServer,
          key: profile.key,
          enabled: profile.enabled,
          preferred: profile.preferred,
        );
  final nameCtrl = TextEditingController(text: current.name);
  final idCtrl = TextEditingController(text: current.idServer);
  final relayCtrl = TextEditingController(text: current.relayServer);
  final apiCtrl = TextEditingController(text: current.apiServer);
  final keyCtrl = TextEditingController(text: current.key);
  var enabled = current.enabled;

  RxString idServerMsg = ''.obs;
  RxString relayServerMsg = ''.obs;
  RxString apiServerMsg = ''.obs;

  final errMsgs = [idServerMsg, relayServerMsg, apiServerMsg];

  try {
    await dialogManager.show((setState, close, context) {
      Future<bool> submit() async {
        setState(() {
          isInProgress = true;
        });
        final next = ServerProfileConfig(
          id: current.id.isEmpty ? _newServerProfileId() : current.id,
          name: nameCtrl.text.trim(),
          idServer: idCtrl.text.trim(),
          relayServer: relayCtrl.text.trim(),
          apiServer: apiCtrl.text.trim(),
          key: keyCtrl.text.trim(),
          enabled: enabled,
          preferred: current.preferred,
        );
        final ret = await _validateServerProfile(next, errMsgs);
        if (ret) {
          final nextProfiles = [...profiles];
          final targetIndex =
              editing ? index! : _findServerProfileIndex(nextProfiles, next);
          if (targetIndex >= 0 && targetIndex < nextProfiles.length) {
            nextProfiles[targetIndex] = next;
          } else {
            nextProfiles.add(next);
          }
          try {
            await onProfilesSaved(nextProfiles);
          } catch (e) {
            debugPrint('Failed to save server profile: $e');
            setState(() {
              isInProgress = false;
            });
            return false;
          }
        }
        setState(() {
          isInProgress = false;
        });
        return ret;
      }

      Future<bool> delete() async {
        if (index == null || index < 0 || index >= profiles.length) {
          return true;
        }
        setState(() {
          isInProgress = true;
        });
        final nextProfiles = [...profiles]..removeAt(index);
        try {
          await onProfilesSaved(nextProfiles);
        } catch (e) {
          debugPrint('Failed to delete server profile: $e');
          setState(() {
            isInProgress = false;
          });
          return false;
        }
        setState(() {
          isInProgress = false;
        });
        return true;
      }

      Widget buildField(
        String label,
        TextEditingController controller,
        String errorMsg, {
        String? Function(String?)? validator,
        bool autofocus = false,
      }) {
        if (isDesktop || isWeb) {
          return Row(
            children: [
              SizedBox(width: 120, child: Text(label)),
              SizedBox(width: 8),
              Expanded(
                child: serverSettingsTextFormField(
                  label: label,
                  controller: controller,
                  errorMsg: errorMsg,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  showLabelText: false,
                  validator: validator,
                  autofocus: autofocus,
                ).workaroundFreezeLinuxMint(),
              ),
            ],
          );
        }

        return serverSettingsTextFormField(
          label: label,
          controller: controller,
          errorMsg: errorMsg,
          validator: validator,
        ).workaroundFreezeLinuxMint();
      }

      return CustomAlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(translate(editing ? 'Edit' : 'Add')))
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 500),
          child: Form(
            child: Obx(
              () => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  buildField(translate('Name'), nameCtrl, ''),
                  SizedBox(height: 8),
                  buildField(
                    translate('ID Server'),
                    idCtrl,
                    idServerMsg.value,
                    autofocus: true,
                  ),
                  SizedBox(height: 8),
                  if (!isIOS && !isWeb) ...[
                    buildField(
                      translate('Relay Server'),
                      relayCtrl,
                      relayServerMsg.value,
                    ),
                    SizedBox(height: 8),
                  ],
                  buildField(
                    translate('API Server'),
                    apiCtrl,
                    apiServerMsg.value,
                    validator: (v) {
                      if (v != null && v.isNotEmpty) {
                        if (!(v.startsWith('http://') ||
                            v.startsWith("https://"))) {
                          return translate("invalid_http");
                        }
                      }
                      return null;
                    },
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: isDesktop || isWeb ? 128 : 0,
                    ),
                    child: ApiServerWarning(
                      controller: apiCtrl,
                      idController: idCtrl,
                      message: translate('api_server_connection_tip'),
                      emptyMessage: translate('api_server_empty_tip'),
                    ),
                  ),
                  SizedBox(height: 8),
                  buildField('Key', keyCtrl, ''),
                  SizedBox(height: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(translate('Enabled')),
                    value: enabled,
                    onChanged: (value) {
                      setState(() {
                        enabled = value;
                      });
                    },
                  ),
                  if (isInProgress)
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (editing)
            dialogButton(
              'Delete',
              onPressed: isInProgress
                  ? null
                  : () async {
                      if (await delete()) {
                        close();
                        showToast(translate('Successful'));
                      }
                    },
              isOutline: true,
              style: TextStyle(color: Colors.red),
            ),
          dialogButton(
            'Cancel',
            onPressed: () {
              close();
            },
            isOutline: true,
          ),
          dialogButton(
            'OK',
            onPressed: isInProgress
                ? null
                : () async {
                    if (await submit()) {
                      close();
                      showToast(translate('Successful'));
                    } else {
                      showToast(translate('Failed'));
                    }
                  },
          ),
        ],
      );
    });
  } finally {
    nameCtrl.dispose();
    idCtrl.dispose();
    relayCtrl.dispose();
    apiCtrl.dispose();
    keyCtrl.dispose();
  }
}

String _newServerProfileId() {
  return 'profile-${DateTime.now().millisecondsSinceEpoch}';
}

int _findServerProfileIndex(
  List<ServerProfileConfig> profiles,
  ServerProfileConfig profile,
) {
  final profileId = profile.id.trim();
  if (profileId.isNotEmpty) {
    final index = profiles.indexWhere((e) => e.id.trim() == profileId);
    if (index >= 0) {
      return index;
    }
  }
  final idServer = profile.idServer.trim().toLowerCase();
  if (idServer.isEmpty) {
    return -1;
  }
  return profiles.indexWhere(
    (e) => e.idServer.trim().toLowerCase() == idServer,
  );
}

Future<bool> _validateServerProfile(
  ServerProfileConfig config,
  List<RxString> errMsgs,
) async {
  String removeEndSlash(String input) {
    if (input.endsWith('/')) {
      return input.substring(0, input.length - 1);
    }
    return input;
  }

  errMsgs[0].value = '';
  errMsgs[1].value = '';
  errMsgs[2].value = '';
  config.idServer = removeEndSlash(config.idServer.trim());
  config.relayServer = removeEndSlash(config.relayServer.trim());
  config.apiServer = removeEndSlash(config.apiServer.trim());
  config.key = config.key.trim();
  config.name =
      config.name.trim().isEmpty ? config.idServer : config.name.trim();
  if (config.idServer.isEmpty) {
    errMsgs[0].value = translate('Invalid server configuration');
    return false;
  }
  errMsgs[0].value = translate(
    await bind.mainTestIfValidServer(
      server: config.idServer,
      testWithProxy: true,
    ),
  );
  if (errMsgs[0].isNotEmpty) {
    return false;
  }
  if (config.relayServer.isNotEmpty) {
    errMsgs[1].value = translate(
      await bind.mainTestIfValidServer(
        server: config.relayServer,
        testWithProxy: true,
      ),
    );
    if (errMsgs[1].isNotEmpty) {
      return false;
    }
  }
  if (config.apiServer.isNotEmpty &&
      !config.apiServer.startsWith('http://') &&
      !config.apiServer.startsWith('https://')) {
    errMsgs[2].value =
        '${translate("API Server")}: ${translate("invalid_http")}';
    return false;
  }
  return true;
}

TextFormField serverSettingsTextFormField({
  required String label,
  required TextEditingController controller,
  required String errorMsg,
  String? Function(String?)? validator,
  bool autofocus = false,
  bool showLabelText = true,
  EdgeInsetsGeometry? contentPadding,
}) {
  return TextFormField(
    controller: controller,
    decoration: InputDecoration(
      labelText: showLabelText ? label : null,
      errorText: errorMsg.isEmpty ? null : errorMsg,
      contentPadding: contentPadding,
    ),
    validator: validator,
    autofocus: autofocus,
    keyboardType: TextInputType.visiblePassword,
    textCapitalization: TextCapitalization.none,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    enableIMEPersonalizedLearning: false,
    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
  );
}

void setPrivacyModeDialog(
  OverlayDialogManager dialogManager,
  List<TToggleMenu> privacyModeList,
  RxString privacyModeState,
) async {
  dialogManager.dismissAll();
  dialogManager.show((setState, close, context) {
    return CustomAlertDialog(
      title: Text(translate('Privacy mode')),
      content: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: privacyModeList
              .map((value) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: value.child,
                    value: value.value,
                    onChanged: value.onChanged,
                  ))
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}
