part of 'home.dart';

const _green = Color(0xff74dcbc);

class _SiteAvatar extends StatelessWidget {
  final String host;
  const _SiteAvatar(this.host);

  @override
  Widget build(BuildContext context) {
    const palette = [mint, _green, Color(0xff8dcaff), rose, Color(0xffffc282)];
    final name = host.startsWith('www.') ? host.substring(4) : host;
    final color = palette[
        name.codeUnits.fold<int>(0, (n, c) => (n * 31 + c) % palette.length)];
    return Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: color.withOpacity(.12),
            borderRadius: BorderRadius.circular(11)),
        child: Text(name.isEmpty ? '·' : name[0].toUpperCase(),
            style: TextStyle(
                color: color, fontSize: 17, fontWeight: FontWeight.w800)));
  }
}

class _QuickTile extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final Color color;
  final VoidCallback action;
  const _QuickTile(
      {required this.label,
      required this.value,
      required this.color,
      required this.icon,
      required this.action});
  @override
  Widget build(BuildContext context) => Material(
      color: panel,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(18),
      child: Ink(
          decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color.withOpacity(.135), color.withOpacity(.025)])),
          child: InkWell(
              onTap: action,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 13, 12, 12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(icon, color: color, size: 23),
                          const SizedBox(width: 4),
                          Expanded(
                              child: Text(value,
                                  textAlign: TextAlign.end,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: color,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)))
                        ]),
                        const SizedBox(height: 12),
                        Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w600)),
                      ])))));
}

class _FilterBar extends StatelessWidget {
  final Map<FeedFilter, int> counts;
  final FeedFilter selected;
  final ValueChanged<FeedFilter> select;
  const _FilterBar(
      {required this.counts, required this.selected, required this.select});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final f in counts.keys)
          Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Semantics(
                  selected: f == selected,
                  button: true,
                  child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => select(f == selected ? FeedFilter.all : f),
                      child: Container(
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              border: Border(
                                  bottom: BorderSide(
                                      width: 2.5,
                                      color: f == selected
                                          ? mint
                                          : Colors.transparent))),
                          child: Text('${f.label ?? "全部"}  ${counts[f]}',
                              style: TextStyle(
                                  color: f == selected ? mint : muted,
                                  fontWeight: f == selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: 14))))))
      ]));
}
