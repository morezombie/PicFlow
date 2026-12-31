part of 'common_ui.dart';

Future<TitleRule?> chooseTitles(
        BuildContext context, TitleRule current, List<Entry> list,
        {bool editing = false, int shared = 1, TitleExamples? examples}) =>
    showModalBottomSheet<TitleRule>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _TitleFilter(current, list, editing, shared, examples));

class _TitleFilter extends StatefulWidget {
  final TitleRule initial;
  final List<Entry> list;
  final bool editing;
  final int shared;
  final TitleExamples? examples;
  const _TitleFilter(
      this.initial, this.list, this.editing, this.shared, this.examples);
  @override
  State<_TitleFilter> createState() => _TitleFilterState();
}

class _TitleFilterState extends State<_TitleFilter> {
  late final include =
      TextEditingController(text: widget.initial.include.join('，'));
  late final exclude =
      TextEditingController(text: widget.initial.exclude.join('，'));

  late final _wanted =
      widget.examples?.phrases(include: true) ?? const <String>[];
  late final _hidden =
      widget.examples?.phrases(include: false) ?? const <String>[];
  TitleRule? _rule;
  String? _problem;
  int _count = 0, _scanned = 0;
  final _preview = <Entry>[];
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _change();
  }

  // Exact totals across all loaded pages. Limit work per event so another
  // keystroke can supersede a long query without leaving a job in a queue.
  void _change() {
    _next?.cancel();
    _rule = null;
    _count = _scanned = 0;
    _preview.clear();
    try {
      final rule = TitleRule.parse(include.text, exclude.text);
      _problem = widget.examples?.conflict(rule);
      _rule = rule;
      if (rule.empty) {
        _preview.addAll(widget.list.take(3));
        _count = _scanned = widget.list.length;
      } else {
        _scan();
      }
    } on FormatException catch (e) {
      _problem = e.message;
    }
  }

  void _scan() {
    final timer = Stopwatch()..start();
    final list = widget.list, rule = _rule!;
    while (_scanned < list.length) {
      final item = list[_scanned++];
      if (rule.accepts(item.label)) {
        _count++;
        if (_preview.length < 3) _preview.add(item);
      }
      if (_scanned % 96 == 0 && timer.elapsedMicroseconds >= 2200) break;
    }
    if (_scanned < list.length) {
      _next = Timer(const Duration(milliseconds: 12), () {
        if (mounted) setState(_scan);
      });
    }
  }

  Widget _terms(TextEditingController field, List<String> terms) {
    final values = field.text
        .split(RegExp(r'[,，、\n]'))
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet();
    return Wrap(spacing: 6, children: [
      for (final term in terms)
        FilterChip(
          label: Text(term),
          selected: values.contains(term),
          onSelected: (add) => setState(() {
            if (add) {
              values.add(term);
            } else {
              values.remove(term);
            }
            field.text = values.join('，');
            field.selection =
                TextSelection.collapsed(offset: field.text.length);
            _change();
          }),
        ),
    ]);
  }

  @override
  void dispose() {
    _next?.cancel();
    include.dispose();
    exclude.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label, String hint) =>
      TextField(
          controller: controller,
          maxLength: 600,
          onChanged: (_) => setState(_change),
          decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              counterText: '',
              border: const OutlineInputBorder()));

  @override
  Widget build(BuildContext context) {
    final rule = _rule;
    final problem = _problem;
    final pending = rule != null &&
        _scanned < widget.list.length &&
        _next?.isActive == true;
    final empty = widget.editing && !pending && _count == 0 && rule != null;
    return SafeArea(
        child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                20, 12, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('按作品标题筛选',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 6),
                  const Text('用逗号分隔多个词。只要包含一个想看的词就显示，排除词优先。留空表示不限。',
                      style: TextStyle(color: muted)),
                  const SizedBox(height: 18),
                  _field(include, '想看', '例如 风景，街拍'),
                  if (_wanted.isNotEmpty) _terms(include, _wanted),
                  const SizedBox(height: 14),
                  _field(exclude, '排除', '例如 预告，合集'),
                  if (_hidden.isNotEmpty) _terms(exclude, _hidden),
                  const SizedBox(height: 14),
                  if (problem != null)
                    Text(problem,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: rose))
                  else if (empty)
                    const Text('当前没有可选的作品，请放宽条件后再进入正文。',
                        style: TextStyle(color: rose))
                  else ...[
                    Text(
                        pending
                            ? '已筛选 $_scanned / ${widget.list.length} 项'
                            : '已读 $_scanned 项中显示 $_count 项',
                        style: const TextStyle(color: mint)),
                    for (final item in _preview)
                      Text(item.label,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 14),
                  Text(
                      '只影响本层作品，包括后续页。${widget.shared > 1 ? "有 ${widget.shared} 种读法共用本层。" : ""}关键词随订阅保存在本机。',
                      style: const TextStyle(color: muted)),
                  const SizedBox(height: 12),
                  Row(children: [
                    TextButton(
                        onPressed: () {
                          include.clear();
                          exclude.clear();
                          setState(_change);
                        },
                        child: const Text('清空')),
                    const Spacer(),
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed:
                            rule == null || empty || pending || problem != null
                                ? null
                                : () => Navigator.pop(context, rule),
                        child: Text(widget.editing ? '应用到预览' : '保存筛选'))
                  ]),
                ])));
  }
}
