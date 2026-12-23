import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 分屏窄条不是"小屏"，而是把一个正常大小的窗口推出屏幕。
///
/// HyperOS 的 9:1 分屏里，占 1 的那一侧只有几十 dp：竖屏是一条横带（宽不变、高约 100 dp），
/// 横屏是一条竖带（高不变、宽约 80 dp）。系统那边应用仍是"完整大小、大部分在屏幕外"，但
/// Flutter 拿到的是被压到几十 dp 的尺寸，`WindowClass` 于是判成 compact，侧栏变抽屉、详情变整页；
/// 拖动分隔条时尺寸连续变化，每跨一次断点就再排一次（2026-12-15）。
///
/// 这里让页面沿用**进入窄条之前**的那套尺寸（[baseline]）：内容按原尺寸排版，被压扁的一侧交给
/// 窗口裁掉，于是窄条里看到的是"正常界面的一部分"，布局本身不动。固定成 320×520 是不对的——
/// 那会把 medium 硬拉成 compact，仍然重排。
class NarrowPaneGuard extends StatelessWidget {
  const NarrowPaneGuard({super.key, required this.child});

  /// 页面能正常显示的最窄宽度（Material 3 compact 的下界）。
  static const double minWidth = 320;

  /// 低于这个高度算"被压扁"：分屏 1/10 约 100 dp，手机横放约 412 dp。
  static const double squashedHeight = 240;

  /// 没有基线时（一开机就在分屏里）用的高度，取 [WindowClass.compactHeight] 之上。
  static const double fallbackHeight = 520;

  /// 最后一个"正常"的窗口尺寸。窄条里沿用它排版，界面才不跟着分屏比例重排。
  static Size? baseline;

  final Widget child;

  /// 这个尺寸需不需要护栏：任一维被压到不合理的小。
  static bool applies(Size size) => size.width < minWidth || size.height < squashedHeight;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    if (!applies(size)) {
      // 正常窗口：记住它，窄条里就用这套尺寸。
      baseline = size;
      return child;
    }
    final base = baseline;
    final narrowX = size.width < minWidth;
    final narrowY = size.height < squashedHeight;
    final width = narrowX ? math.max(minWidth, base?.width ?? 0) : size.width;
    final height = narrowY ? math.max(fallbackHeight, base?.height ?? 0) : size.height;
    if (width == size.width && height == size.height) return child;
    // The insets on a squashed axis belong to the part that is off screen; keeping them would eat
    // most of what is left of the visible strip.
    final data = media.copyWith(
      size: Size(width, height),
      padding: media.padding.copyWith(
        left: narrowX ? 0 : null,
        right: narrowX ? 0 : null,
        top: narrowY ? 0 : null,
        bottom: narrowY ? 0 : null,
      ),
      viewPadding: media.viewPadding.copyWith(
        left: narrowX ? 0 : null,
        right: narrowX ? 0 : null,
        top: narrowY ? 0 : null,
        bottom: narrowY ? 0 : null,
      ),
      viewInsets: media.viewInsets.copyWith(
        left: narrowX ? 0 : null,
        right: narrowX ? 0 : null,
        top: narrowY ? 0 : null,
        bottom: narrowY ? 0 : null,
      ),
    );
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: width,
        maxWidth: width,
        minHeight: height,
        maxHeight: height,
        child: MediaQuery(data: data, child: child),
      ),
    );
  }
}
