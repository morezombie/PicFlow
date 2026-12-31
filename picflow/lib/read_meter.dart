part of 'common_ui.dart';

/// Keep progress local to this line. A busy transfer shouldn't rebuild
/// the parent list, its images or the form that owns the typed address.
class ReadMeter extends StatefulWidget {
  final ReadActivity activity;
  final VoidCallback stop;
  const ReadMeter(this.activity, {super.key, required this.stop});
  @override
  State<ReadMeter> createState() => _ReadMeterState();
}

class _ReadMeterState extends State<ReadMeter> {
  late VoidCallback detach;
  ReadUpdate? latest;
  Timer? settle;
  bool delayed = false;

  void _watch() {
    latest = null;
    delayed = false;
    settle = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => delayed = true);
    });
    detach = widget.activity.listen((value) {
      latest = value;
      if (mounted && delayed) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(covariant ReadMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activity, widget.activity)) {
      settle?.cancel();
      detach();
      _watch();
    }
  }

  @override
  void dispose() {
    settle?.cancel();
    detach();
    super.dispose();
  }

  String get caption {
    if (!delayed) return '正在读取网页';
    final bytes = latest?.bytes ?? 0;
    return switch (latest?.step) {
      ReadStep.waiting => '正在等待可用连接',
      ReadStep.connecting => '正在等待网站回应',
      ReadStep.receiving => bytes < 1024 ? '正在接收网页' : '已接收 ${bytes ~/ 1024} KB',
      ReadStep.indexing => '正在整理链接和媒体',
      null => '正在读取网页',
    };
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(children: [
              Expanded(
                  child: Text(caption, style: const TextStyle(color: muted))),
              TextButton(onPressed: widget.stop, child: const Text('停止')),
            ]),
          ),
        ],
      );
}
