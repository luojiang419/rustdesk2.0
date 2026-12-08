import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/tcp_tunnel_page.dart';
import 'package:flutter_hbb/desktop/pages/wireless_display_page.dart';
import 'package:flutter_hbb/models/tcp_tunnel_model.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
// import 'package:flutter/services.dart';

import '../../common/shared_state.dart';

class DesktopTabPage extends StatefulWidget {
  const DesktopTabPage({Key? key}) : super(key: key);

  @override
  State<DesktopTabPage> createState() => _DesktopTabPageState();

  static Future<void> openTcpTunnel(String id,
      {String? password,
      String loginMethod = '',
      bool? isSharedPassword,
      bool? forceRelay,
      String? connToken}) async {
    Get.find<DesktopTabController>().jumpToByKey(kTabLabelTcpTunnelPage);
    await Get.find<TcpTunnelModel>().open(id,
        password: password,
        loginMethod: loginMethod,
        isSharedPassword: isSharedPassword,
        forceRelay: forceRelay,
        connToken: connToken);
    await windowOnTop(null);
  }

  static void onAddSetting(
      {SettingsTabKey initialPage = SettingsTabKey.general}) {
    try {
      DesktopTabController tabController = Get.find<DesktopTabController>();
      tabController.add(TabInfo(
          key: kTabLabelSettingPage,
          label: kTabLabelSettingPage,
          selectedIcon: Icons.build_sharp,
          unselectedIcon: Icons.build_outlined,
          page: DesktopSettingPage(
            key: const ValueKey(kTabLabelSettingPage),
            initialTabkey: initialPage,
          )));
    } catch (e) {
      debugPrintStack(label: '$e');
    }
  }
}

class _DesktopTabPageState extends State<DesktopTabPage> {
  final tabController = DesktopTabController(tabType: DesktopTabType.main);
  final tunnelModel = TcpTunnelModel();

  _DesktopTabPageState() {
    RemoteCountState.init();
    Get.put<DesktopTabController>(tabController);
    Get.put<TcpTunnelModel>(tunnelModel);
    tabController.add(TabInfo(
        key: kTabLabelHomePage,
        label: kTabLabelHomePage,
        selectedIcon: Icons.home_sharp,
        unselectedIcon: Icons.home_outlined,
        closable: false,
        page: DesktopHomePage(
          key: const ValueKey(kTabLabelHomePage),
        )));
    if (!bind.isIncomingOnly()) {
      if (!bind.isDisableSettings()) DesktopTabPage.onAddSetting();
      tabController.add(TabInfo(
          key: kTabLabelTcpTunnelPage,
          label: kTabLabelTcpTunnelPage,
          selectedIcon: Icons.account_tree,
          unselectedIcon: Icons.account_tree_outlined,
          closable: false,
          page: TcpTunnelPage(
              key: const ValueKey(kTabLabelTcpTunnelPage),
              model: tunnelModel)));
      if (isMacOS || isWindows) {
        tabController.add(TabInfo(
            key: kTabLabelWirelessDisplayPage,
            label: kTabLabelWirelessDisplayPage,
            selectedIcon: Icons.cast_connected,
            unselectedIcon: Icons.cast_connected_outlined,
            closable: false,
            page: const WirelessDisplayPage(
                key: ValueKey(kTabLabelWirelessDisplayPage))));
      }
      tabController.jumpToByKey(kTabLabelHomePage);
    }
    if (bind.isIncomingOnly()) {
      tabController.onSelected = (key) {
        if (key == kTabLabelHomePage) {
          windowManager.setSize(getIncomingOnlyHomeSize());
          setResizable(false);
        } else {
          windowManager.setSize(getIncomingOnlySettingsSize());
          setResizable(true);
        }
      };
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!bind.isIncomingOnly()) {
        tunnelModel.restore();
        if (isMacOS || isWindows) {
          bind.mainGetCommon(key: 'wireless-display:desktop-start');
        }
      }
    });
    // HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  /*
  bool _handleKeyEvent(KeyEvent event) {
    if (!mouseIn && event is KeyDownEvent) {
      print('key down: ${event.logicalKey}');
      shouldBeBlocked(_block, canBeBlocked);
    }
    return false; // allow it to propagate
  }
  */

  @override
  void dispose() {
    // HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    Get.delete<DesktopTabController>();
    Get.delete<TcpTunnelModel>();
    tunnelModel.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabWidget = Container(
        child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.background,
            body: DesktopTab(
              showTitle: true,
              showMaximize: bind.isIncomingOnly(),
              controller: tabController,
              tail: Offstage(
                offstage: bind.isIncomingOnly() || bind.isDisableSettings(),
                child: ActionIcon(
                  message: 'Settings',
                  icon: IconFont.menu,
                  onTap: DesktopTabPage.onAddSetting,
                  isClose: false,
                ),
              ),
            )));
    return !bind.isIncomingOnly() || isMacOS || kUseCompatibleUiMode
        ? tabWidget
        : Obx(
            () => DragToResizeArea(
              resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
              enableResizeEdges: windowManagerEnableResizeEdges,
              child: tabWidget,
            ),
          );
  }
}
