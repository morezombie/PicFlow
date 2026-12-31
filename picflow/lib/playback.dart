part of 'reader.dart';

class Playback extends StatefulWidget {
  final Entry item;
  final Uri page;
  final Saved? album;
  final ReadPlan? plan;
  final ValueChanged<ReadReport>? report;
  const Playback(this.item, this.page,
      {super.key, this.album, this.plan, this.report});
  @override
  State<Playback> createState() => _PlaybackState();
}

class _PlaybackState extends State<Playback> {
  final _life = Cancellation();
  late Entry _film = widget.item;
  bool _opening = false;
  String? _problem;
  VideoPlayerController? _local;
  int _quality = 0;
  bool _viewed = false;
  MediaOrigin? get _origin {
    final plan = widget.plan ?? widget.album?.plan;
    if (plan == null) return null;
    final origin = MediaOrigin(widget.page, plan, _film);
    return origin.renewable ? origin : null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _play();
    });
  }

  @override
  void dispose() {
    _life.cancel();
    _detach();
    super.dispose();
  }

  void _detach() {
    final player = _local;
    _local = null;
    if (player != null) {
      player.removeListener(_observe);
      unawaited(player.dispose());
    }
  }

  void _record() {
    if (_viewed) return;
    _viewed = true;
    library.record(widget.album?.item ?? widget.item);
    widget.report?.call(ReadReport.now(Evidence.played));
  }

  void _observe() {
    final player = _local;
    if (!mounted || player == null || _opening) return;
    if (player.value.hasError) {
      setState(() => _problem = '当前视频源无法播放，请换一个播放源或重新读取作品。');
    } else if (player.value.isPlaying &&
        player.value.position.inMilliseconds >= 500) {
      _record();
    }
  }

  Future<void> _play({bool renew = false, int? quality}) async {
    if (_opening) return;
    final resume = _local?.value.position ?? Duration.zero;
    _detach();
    setState(() {
      _opening = true;
      _problem = null;
      _quality = quality ?? 0;
    });
    try {
      if (renew && _origin != null) _film = await _origin!.renew(_life);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (browserAvailable) {
        final viewed = await playNative(_film, widget.page);
        if (!mounted) return;
        if (viewed) _record();
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
        return;
      }
      final streams = _film.availableStreams;
      if (_quality >= streams.length) throw const FormatException('没有可播放的视频源');
      final player = VideoPlayerController.networkUrl(streams[_quality].url,
          httpHeaders: {'Referer': '${widget.page.origin}/'});
      _local = player;
      await player.initialize().timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (resume > Duration.zero && resume < player.value.duration) {
        await player.seekTo(resume);
      }
      if (!mounted) return;
      player.addListener(_observe);
      await player.play();
    } catch (e) {
      if (!mounted) return;
      _detach();
      _problem = switch (e) {
        FormatException(:final message) => message,
        PlatformException(:final code, :final message)
            when browserAvailable && code == 'playback' =>
          message ?? '无法播放视频',
        SocketException() || TimeoutException() => '连接超时，请稍后重试。',
        MissingPluginException() || UnimplementedError() => '此平台未安装可用的播放器。',
        _ => '当前播放源不可用，请重试或切换播放源。',
      };
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final streams = _film.availableStreams;
    final player = _local;
    return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            title:
                Text(_film.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              MarkButtons(
                  widget.album ?? Saved(widget.item, widget.page, widget.plan)),
              if (!browserAvailable && streams.length > 1)
                PopupMenuButton<int>(
                    enabled: !_opening,
                    tooltip: '切换播放源',
                    onSelected: (n) => _play(quality: n),
                    itemBuilder: (_) => [
                          for (final (n, stream) in streams.indexed)
                            CheckedPopupMenuItem(
                                value: n,
                                checked: n == _quality,
                                child: Text('${n + 1} · ${stream.label}'))
                        ])
            ]),
        body: SafeArea(
            child: _opening
                ? const Center(child: CircularProgressIndicator())
                : _problem == null && player != null
                    ? _controls(player)
                    : Center(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_problem != null)
                                    Text(_problem!,
                                        textAlign: TextAlign.center),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                      onPressed: () => _play(quality: _quality),
                                      icon: const Icon(Icons.play_arrow),
                                      label: const Text('重新播放')),
                                  if (_origin != null)
                                    TextButton(
                                        onPressed: () => _play(renew: true),
                                        child: const Text('从原作品更新视频地址')),
                                  if (browserAvailable &&
                                      !directVideo(widget.page))
                                    TextButton(
                                        onPressed: () =>
                                            showSite(context, widget.page),
                                        child: const Text('查看原网页'))
                                ])))));
  }

  Widget _controls(VideoPlayerController player) => Column(children: [
        Expanded(
            child: Center(
                child: AspectRatio(
                    aspectRatio: player.value.aspectRatio,
                    child: VideoPlayer(player)))),
        ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: player,
            builder: (ctx, v, child) => Row(children: [
                  IconButton(
                      tooltip: v.isPlaying ? '暂停' : '播放',
                      onPressed: v.isPlaying ? player.pause : player.play,
                      icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow)),
                  Expanded(
                      child:
                          VideoProgressIndicator(player, allowScrubbing: true)),
                  Text(
                      '  ${v.position.inSeconds} / ${v.duration.inSeconds} s  '),
                ]))
      ]);
}
