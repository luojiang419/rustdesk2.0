import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

const mainWindowDesignSize = Size(920, 679);
const _referenceScreenSize = Size(1920, 1080);

Size mainWindowSizeForScreen(Size screen, Size workArea) {
  final screenScale = math.min(screen.width / _referenceScreenSize.width,
      screen.height / _referenceScreenSize.height);
  final fitScale = math.min(workArea.width / mainWindowDesignSize.width,
      workArea.height / mainWindowDesignSize.height);
  return mainWindowDesignSize * math.min(screenScale, fitScale);
}

Future<void> fitMainWindowToScreen() async {
  final window = await window_size.getWindowInfo();
  final screen = window.screen;
  if (screen == null) return;

  final workArea = screen.visibleFrame;
  final size = mainWindowSizeForScreen(screen.frame.size, workArea.size);
  final frame = window.frame;
  final target = Rect.fromLTWH(
    frame.left.clamp(workArea.left, workArea.right - size.width).toDouble(),
    frame.top.clamp(workArea.top, workArea.bottom - size.height).toDouble(),
    size.width,
    size.height,
  );
  // Native window managers round the bounds to whole pixels or points.
  if ((frame.size.width - target.width).abs() < 1 &&
      (frame.size.height - target.height).abs() < 1 &&
      (frame.topLeft - target.topLeft).distanceSquared < 1) {
    return;
  }
  await windowManager.setBounds(target, ignoreDevicePixelRatio: isWindows);
}
