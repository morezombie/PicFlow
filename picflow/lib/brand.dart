import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'common_ui.dart';

/// The launcher and the in-app mark share a single drawing.
class FlowMark extends CustomPainter {
  final bool adaptive;
  // iOS applies its own icon mask after installation.
  final bool rounded;
  const FlowMark({this.adaptive = false, this.rounded = true});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    const box = Rect.fromLTWH(0, 0, 100, 100);
    final paint = Paint();
    if (!adaptive) {
      if (rounded) {
        canvas
            .clipRRect(RRect.fromRectAndRadius(box, const Radius.circular(26)));
      }
      canvas.drawRect(
          box,
          paint
            ..shader = const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xffac91ff),
                  Color(0xff6558ef),
                  Color(0xff352994)
                ],
                stops: [
                  0,
                  .51,
                  1
                ]).createShader(box));
    } else {
      canvas.translate(16, 16);
      canvas.scale(.68);
    }
    canvas.drawCircle(
        const Offset(68, 29),
        10.5,
        paint
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xffffedaf), Color(0xffff977f)])
              .createShader(const Rect.fromLTWH(57, 18, 22, 22)));
    final ridge = Path()
      ..moveTo(12, 66)
      ..lineTo(33, 30)
      ..cubicTo(36, 25, 42, 25, 45, 30)
      ..lineTo(64, 60)
      ..cubicTo(48, 78, 22, 80, 12, 66)
      ..close();
    canvas.drawPath(
        ridge,
        paint
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xffffffff),
                Color(0xffc4d4ff),
                Color(0xff7585ff)
              ]).createShader(const Rect.fromLTWH(12, 26, 50, 44)));
    final fold = Path()
      ..moveTo(12, 66)
      ..cubicTo(29, 68, 37, 48, 53, 48)
      ..cubicTo(67, 48, 75, 61, 88, 51)
      ..cubicTo(85, 64, 70, 77, 47, 78)
      ..cubicTo(31, 79, 17, 73, 12, 66);
    canvas.drawPath(
        fold,
        paint
          ..shader = const LinearGradient(colors: [
            Color(0xff5343df),
            Color(0xff886eff),
            Color(0xffe4befd)
          ]).createShader(const Rect.fromLTWH(22, 48, 66, 30)));
    final wave = Path()
      ..moveTo(12, 66)
      ..cubicTo(45, 82, 59, 35, 88, 51)
      ..cubicTo(85, 62, 72, 80, 46, 81)
      ..cubicTo(29, 82, 17, 74, 12, 66);
    canvas.drawPath(
        wave,
        paint
          ..shader = const LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                Color(0xffebffff),
                Color(0xff79f2f4),
                Color(0xff419eff)
              ]).createShader(const Rect.fromLTWH(18, 50, 70, 31)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(FlowMark oldDelegate) =>
      adaptive != oldDelegate.adaptive || rounded != oldDelegate.rounded;
}

class BrandButton extends StatelessWidget {
  const BrandButton({super.key});

  Future<void> _about(BuildContext context) async {
    String version;
    try {
      final info = await PackageInfo.fromPlatform();
      version = '版本 ${info.version}  ·  构建 ${info.buildNumber}';
    } on Exception {
      version = '无法读取版本号';
    }
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        builder: (ctx) => SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 30),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(
                          child: CustomPaint(
                              size: Size.square(78), painter: FlowMark())),
                      const SizedBox(height: 16),
                      const Text('图流  PicFlow',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(version,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: muted, fontSize: 15)),
                      const SizedBox(height: 24),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('关闭')),
                    ]))));
  }

  @override
  Widget build(BuildContext context) => Tooltip(
      message: '查看版本号',
      child: InkWell(
          onTap: () => _about(context),
          borderRadius: BorderRadius.circular(14),
          child: const SizedBox(
              height: 50,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                CustomPaint(size: Size.square(36), painter: FlowMark()),
                SizedBox(width: 10),
                Flexible(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('图流',
                            maxLines: 1,
                            style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1))))
              ]))));
}
