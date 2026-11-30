import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/pages/port_forward_page.dart';
import 'package:flutter_hbb/models/tcp_tunnel_model.dart';

class TcpTunnelPage extends StatefulWidget {
  const TcpTunnelPage({Key? key, required this.model}) : super(key: key);

  final TcpTunnelModel model;

  @override
  State<TcpTunnelPage> createState() => _TcpTunnelPageState();
}

class _TcpTunnelPageState extends State<TcpTunnelPage>
    with AutomaticKeepAliveClientMixin {
  final _idController = TextEditingController();

  void _addPeer() {
    final id = _idController.text.trim();
    if (id.isEmpty) return;
    connect(context, id, isTcpTunneling: true);
    _idController.clear();
  }

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return AnimatedBuilder(
      animation: widget.model,
      builder: (context, _) {
        final model = widget.model;
        final selected =
            model.peers.indexWhere((p) => p.id == model.selectedId);
        return Column(children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('TCP隧道', style: TextStyle(fontSize: 22)),
              const SizedBox(height: 8),
              const Text('统一管理远端设备的端口转发。切换标签或隐藏主窗口后继续运行，退出程序后停止。'),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _idController,
                    decoration: const InputDecoration(
                        labelText: '远端设备连接码', hintText: '输入连接码或 IP 地址'),
                    onSubmitted: (_) => _addPeer(),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                    onPressed: _addPeer,
                    icon: const Icon(Icons.add),
                    label: const Text('添加设备')),
              ]),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: model.peers.isEmpty
                ? const Center(
                    child: Text('尚未添加隧道设备\n添加设备后，可配置多条 TCP 端口转发。',
                        textAlign: TextAlign.center))
                : Column(children: [
                    SizedBox(
                      height: 54,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        children: model.peers
                            .map((peer) => Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    avatar: Icon(Icons.circle,
                                        size: 10,
                                        color: peer.ffi == null
                                            ? Colors.grey
                                            : Colors.green),
                                    label: Text(peer.id),
                                    selected: peer.id == model.selectedId,
                                    onSelected: (_) => model.select(peer.id),
                                  ),
                                ))
                            .toList(),
                      ),
                    ),
                    Expanded(
                      child: IndexedStack(
                        index: selected,
                        children: model.peers
                            .map((peer) => Column(
                                  key: ValueKey(peer.id),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 20),
                                      child: Row(children: [
                                        Expanded(
                                            child: Text(
                                                '${peer.id} · ${peer.ffi == null ? '已停止' : '已启用'}')),
                                        TextButton.icon(
                                          onPressed: peer.stopping != null
                                              ? null
                                              : () {
                                                  if (peer.ffi == null) {
                                                    model.open(peer.id);
                                                  } else {
                                                    model.stop(peer);
                                                  }
                                                },
                                          icon: Icon(peer.ffi == null
                                              ? Icons.play_arrow
                                              : Icons.stop),
                                          label: Text(
                                              peer.ffi == null ? '启动' : '停止'),
                                        ),
                                        TextButton(
                                          onPressed: peer.stopping != null
                                              ? null
                                              : () => model.remove(peer),
                                          child: const Text('移除设备'),
                                        ),
                                      ]),
                                    ),
                                    Expanded(
                                      child: peer.ffi == null
                                          ? const Center(
                                              child:
                                                  Text('隧道已停止，启动后恢复已保存的转发规则。'))
                                          : PortForwardPage(
                                              key:
                                                  ValueKey(peer.ffi!.sessionId),
                                              id: peer.id,
                                              password: null,
                                              isRDP: false,
                                              isSharedPassword: null,
                                              managedFFI: peer.ffi,
                                            ),
                                    ),
                                  ],
                                ))
                            .toList(),
                      ),
                    ),
                  ]),
          ),
        ]);
      },
    );
  }

  @override
  bool get wantKeepAlive => true;
}
