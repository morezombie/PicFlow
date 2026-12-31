part of 'teach_page.dart';

/// Keep the current route, including scroll position, learned examples and
/// selections, until the owner accepts the write. The gate also guards
/// keyboard actions and the system back gesture during asynchronous I/O.
abstract class SaveBoundary<T extends StatefulWidget> extends State<T> {
  bool _writing = false;
  bool get writing => _writing;
  Future<bool> accept(Future<bool> Function() write) async {
    if (!mounted || _writing) return false;
    setState(() => _writing = true);
    try {
      final saved = await write();
      return saved && mounted;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(error is FormatException
                ? error.message
                : '保存失败，选中的内容仍保留在本页。')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Widget content(BuildContext context);
  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !writing,
      child: Stack(fit: StackFit.expand, children: [
        ExcludeFocus(excluding: writing, child: content(context)),
        if (writing) ...[
          const ModalBarrier(dismissible: false, color: Colors.black38),
          const Center(
              child: CircularProgressIndicator(semanticsLabel: '正在保存')),
        ]
      ]));
}
