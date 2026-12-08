import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/desktop/widgets/main_window_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1080p uses the design size and 4K doubles both dimensions', () {
    expect(
        mainWindowSizeForScreen(const Size(1920, 1080), const Size(1920, 1040)),
        mainWindowDesignSize);
    expect(
        mainWindowSizeForScreen(const Size(3840, 2160), const Size(3840, 2080)),
        mainWindowDesignSize * 2);
  });

  test('portrait and ultrawide screens fit without distorting the window', () {
    expect(
        mainWindowSizeForScreen(const Size(1080, 1920), const Size(1080, 1880)),
        mainWindowDesignSize * (1080 / 1920));
    expect(
        mainWindowSizeForScreen(const Size(3440, 1440), const Size(3440, 1400)),
        mainWindowDesignSize * (1440 / 1080));
  });

  test('the available work area limits the scale when smaller than the window',
      () {
    final size =
        mainWindowSizeForScreen(const Size(1920, 1080), const Size(1920, 600));
    expect(size.height, closeTo(600, 0.001));
    expect(size.aspectRatio, closeTo(mainWindowDesignSize.aspectRatio, 0.001));
  });
}
