import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'storage/domain_vault.dart';

enum Metric { launch, daily, subscribe, parseError, download }

class Release {
  final int code, size;
  final String version, hash, notes;
  const Release._(this.code, this.size, this.version, this.hash, this.notes);

  static Release parse(String json) {
    if (jsonDecode(json)
        case {
          'code': int code,
          'size': int size,
          'version': String version,
          'sha256': String hash,
          'notes': String notes
        }) {
      if (code > 0 &&
          code <= 2100000000 &&
          size > 0 &&
          size <= 200 * 1024 * 1024 &&
          RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(version) &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) &&
          notes.length <= 512) {
        return Release._(code, size, version, hash, notes);
      }
    }
    throw const FormatException('版本信息无效');
  }

  bool newerThan(int installed) => code > installed;
  Future<bool> valid(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).single).toString() == hash;
}

class Updates {
  static const base = String.fromEnvironment('PICFLOW_SERVICE_URL');
  static const platform = MethodChannel('local.picflow/update');
  static bool get enabled => Platform.isAndroid && base.startsWith('https://');
  static int build = 0;
  static String version = '';
  static bool automatic = true, consent = false;
  static String _lastDay = '', _activeDay = '';
  static late File _prefs;
  static Future<void> _saving = Future.value();
  static HttpClient? _metrics;
  static String get today =>
      DateTime.now().toUtc().toIso8601String().split('T').first;

  static Future<void> save() {
    final data = jsonEncode({
      'auto': automatic,
      'consent': consent,
      'checked': _lastDay,
      'active': _activeDay
    });
    final write = _saving.then((_) => replacePrivateText(_prefs, data));
    _saving = write.catchError((_) {});
    return write;
  }

  static Future<void> start(BuildContext context) async {
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      _prefs =
          File('${(await getApplicationSupportDirectory()).path}/updates.json');
      if (await _prefs.exists()) {
        try {
          final p = jsonDecode(await _prefs.readAsString());
          automatic = p['auto'] != false;
          _lastDay = p['checked'] as String;
          _activeDay = p['active'] as String;
          consent = p['consent'] == true;
        } catch (_) {
          automatic = false;
          consent = false;
        }
      }
      build = int.parse(info.buildNumber);
      unawaited(report(Metric.launch));
      if (!automatic || _lastDay == today) return;
      final latest = await check();
      if (automatic &&
          latest.newerThan(build) &&
          context.mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await showUpdateSettings(context, latest);
      }
    } catch (_) {
      // Startup and reading must work offline.
    }
  }

  static HttpClient client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'PicFlow';

  static Future<Release> check() async {
    final http = client();
    try {
      final request = await http.getUrl(Uri.parse('$base/v1/version'));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) throw const HttpException('版本服务不可用');
      final bytes = await response
          .expand((part) => part)
          .take(8193)
          .toList()
          .timeout(const Duration(seconds: 10));
      if (bytes.length > 8192) throw const FormatException();
      final release = Release.parse(utf8.decode(bytes));
      _lastDay = today;
      await save();
      return release;
    } finally {
      http.close(force: true);
    }
  }

  static Future<void> setConsent(bool value) async {
    consent = value;
    if (!value) {
      _metrics?.close(force: true);
      _metrics = null;
    }
    try {
      await save();
    } catch (_) {
      consent = false;
      rethrow;
    }
    if (value) unawaited(report(Metric.daily));
  }

  static Future<void> report(Metric event) async {
    if (!enabled || !consent || build == 0) return;
    final date = today;
    if (event == Metric.daily && _activeDay == date) return;
    try {
      final api = await platform.invokeMethod<int>('sdk');
      if (!consent || api == null) return;
      final http = _metrics ??= client();
      final request = await http.postUrl(Uri.parse('$base/v1/events'));
      if (!consent) {
        request.abort();
        return;
      }
      final data = utf8
          .encode(jsonEncode({'event': event.name, 'code': build, 'api': api}));
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.contentLength = data.length;
      request.add(data);
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      await response.drain<void>().timeout(const Duration(seconds: 8));
      if (response.statusCode != 204 || !consent) return;
      if (event == Metric.daily) {
        _activeDay = date;
        await save();
      }
      if (event == Metric.launch) await report(Metric.daily);
    } catch (_) {
      // Drop failed events. Never queue or replay user activity.
    }
  }
}

class ApkDownload {
  final http = Updates.client();
  void cancel() => http.close(force: true);
  Future<void> fetch(Release release, ValueChanged<double> progress) async {
    final dir =
        await Directory('${(await getTemporaryDirectory()).path}/updates')
            .create();
    final file = File('${dir.path}/${release.code}.apk');
    final part = File('${file.path}.part');
    try {
      if (await release.valid(file)) return;
      await for (final item in dir.list(followLinks: false)) {
        if (item is File && item.path.endsWith('.apk')) await item.delete();
      }
      final request = await http
          .getUrl(Uri.parse('${Updates.base}/releases/${release.code}.apk'));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 ||
          response.contentLength != release.size) {
        throw const HttpException('文件信息不匹配');
      }
      final sink = await part.open(mode: FileMode.write);
      var received = 0;
      var percent = -1;
      try {
        await for (final chunk
            in response.timeout(const Duration(seconds: 25))) {
          received += chunk.length;
          if (received > release.size) throw const FormatException();
          await sink.writeFrom(chunk);
          final next = received * 100 ~/ release.size;
          if (next != percent) {
            percent = next;
            progress(received / release.size);
          }
        }
      } finally {
        await sink.close();
      }
      if (!await release.valid(part)) throw const FormatException();
      await part.rename(file.path);
      unawaited(Updates.report(Metric.download));
    } finally {
      cancel();
      if (await part.exists()) await part.delete();
    }
  }
}

Future<void> showUpdateSettings(BuildContext context, [Release? release]) =>
    showDialog<void>(context: context, builder: (_) => _UpdateDialog(release));

class _UpdateDialog extends StatefulWidget {
  final Release? release;
  const _UpdateDialog(this.release);
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late Release? latest = widget.release;
  bool busy = false;
  double? progress;
  String message = '';
  ApkDownload? download;
  @override
  void dispose() {
    download?.cancel();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || Updates.build == 0) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } on FormatException {
      message = '校验失败，已停止更新。请重新检查。';
      latest = null;
    } on PlatformException catch (error) {
      message = error.code == 'invalid'
          ? '安装包的应用标识、版本或签名不匹配，已停止更新。'
          : '无法打开安装器，请检查系统安装权限。';
    } catch (_) {
      message = '操作未完成，请检查网络和可用空间后重试。';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  Future<void> check() async {
    final release = await Updates.check();
    if (release.newerThan(Updates.build)) {
      latest = release;
    } else {
      message = '已是最新版本';
    }
  }

  Future<void> install() async {
    final release = latest!;
    download = ApkDownload();
    await download!.fetch(release, (value) {
      if (mounted) setState(() => progress = value);
    });
    if (!mounted) return;
    final opened =
        await Updates.platform.invokeMethod<bool>('install', release.code);
    message = opened == true ? '请在系统安装窗口中确认。' : '请允许图流安装应用，返回后再次点「安装更新」。';
  }

  @override
  Widget build(BuildContext context) {
    final release = latest;
    return AlertDialog(
      scrollable: true,
      title: Text(release == null ? '更新与隐私' : '发现新版本 ${release.version}'),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前版本 ${Updates.version}'),
            if (release != null) ...[
              const SizedBox(height: 12),
              Text(
                  '${release.notes}\n${(release.size / 1048576).toStringAsFixed(1)} MB'),
            ],
            if (busy)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: LinearProgressIndicator(value: progress)),
            if (message.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(message)),
            const Divider(height: 28),
            SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动检查更新'),
                subtitle: const Text('每天启动时最多检查一次，安装前询问。'),
                value: Updates.automatic,
                onChanged: busy
                    ? null
                    : (value) => run(() async {
                          Updates.automatic = value;
                          await Updates.save();
                        })),
            SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('分享匿名统计'),
                subtitle: const Text(
                    '发送版本、Android API 等级及启动、日活、订阅成功、解析失败、更新下载次数。无设备标识、网址或阅读内容。可随时关闭。'),
                value: Updates.consent,
                onChanged: busy
                    ? null
                    : (value) => run(() => Updates.setConsent(value))),
          ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(busy ? '取消' : '关闭')),
        FilledButton(
            onPressed:
                busy ? null : () => run(release == null ? check : install),
            child: Text(release == null ? '检查更新' : '安装更新')),
      ],
    );
  }
}
