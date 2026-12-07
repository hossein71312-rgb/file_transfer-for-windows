import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'service.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final service = TransferService();
  await service.init();
  runApp(App(service: service));
}

ThemeData _theme(Brightness b) => ThemeData(
      useMaterial3: true,
      brightness: b,
      colorSchemeSeed: const Color(0xFF0E7C86),
      fontFamily: 'Vazirmatn',
    );

class App extends StatelessWidget {
  final TransferService service;
  const App({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'انتقال فایل',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: HomePage(service: service),
    );
  }
}

class HomePage extends StatefulWidget {
  final TransferService service;
  const HomePage({super.key, required this.service});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  TransferService get s => widget.service;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePermission());
  }

  // ---------------- permissions / helpers ----------------

  Future<bool> _hasAccess() async {
    if (!Platform.isAndroid) return true;
    return await Permission.manageExternalStorage.isGranted ||
        await Permission.storage.isGranted;
  }

  Future<void> _ensurePermission() async {
    if (await _hasAccess()) return;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('دسترسی به فایل‌ها'),
        content: const Text(
            'برای ذخیره فایل در پوشه‌ای که خودتان انتخاب می‌کنید، در صفحه بعد «دسترسی به همه فایل‌ها» را روشن کنید.'),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('باشه')),
        ],
      ),
    );
    await Permission.manageExternalStorage.request();
    if (!await Permission.manageExternalStorage.isGranted) {
      await Permission.storage.request();
    }
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 3)));
  }

  Future<String?> _ask(String title, String hint,
      {String initial = '', TextInputType? type, int? maxLength, int maxLines = 1}) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: maxLines > 1 ? TextInputType.multiline : type,
          maxLines: maxLines,
          minLines: maxLines > 1 ? 3 : 1,
          maxLength: maxLength,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: maxLines == 1 ? (v) => Navigator.pop(c, v.trim()) : null,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('لغو')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: const Text('تأیید')),
        ],
      ),
    );
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _toast('کپی شد');
  }

  // ---------------- actions ----------------

  Future<void> _editName() async {
    final v = await _ask('نام این دستگاه', 'مثلاً گوشی علی', initial: s.name);
    if (v != null && v.isNotEmpty) await s.setName(v);
  }

  Future<void> _addManual() async {
    final v = await _ask('آدرس IP دستگاه مقابل', 'مثلاً 192.168.1.20',
        type: TextInputType.number);
    if (v == null || v.isEmpty) return;
    final err = await s.addManual(v);
    if (err != null) _toast(err);
  }

  Future<void> _chooseDir() async {
    if (!await _hasAccess()) await _ensurePermission();
    final d = await FilePicker.platform
        .getDirectoryPath(dialogTitle: 'پوشه ذخیره را انتخاب کنید');
    if (d != null) await s.setSaveDir(d);
  }

  Future<void> _openDir() async {
    try {
      final dir = Directory(s.saveDir);
      if (!await dir.exists()) await dir.create(recursive: true);
      await Process.run('explorer.exe', [s.saveDir]);
    } catch (_) {
      _toast('باز نشد');
    }
  }

  Future<void> _showInFolder(String path) async {
    try {
      await Process.run('explorer.exe', ['/select,', path]);
    } catch (_) {
      _toast('باز نشد');
    }
  }

  Future<String?> _ensurePin(Peer peer) async {
    String? pin = s.savedPin(peer);
    for (var i = 0; i < 3; i++) {
      pin ??= await _ask('رمز ${peer.name}', 'رمز ۴ رقمی روی صفحه دستگاه مقابل',
          type: TextInputType.number, maxLength: 4);
      if (pin == null || pin.isEmpty) return null;
      final code = await s.checkPin(peer, pin);
      if (code == 200) {
        await s.savePin(peer, pin);
        return pin;
      }
      if (code == 403) {
        await s.savePin(peer, null);
        pin = null;
        _toast('رمز اشتباه است');
      } else {
        _toast('اتصال به ${peer.name} برقرار نشد');
        return null;
      }
    }
    return null;
  }

  Future<void> _sendPaths(Peer peer, List<String> paths) async {
    final pin = await _ensurePin(peer);
    if (pin == null) return;
    for (final path in paths) {
      await s.sendFile(peer, pin, File(path));
    }
  }

  Future<void> _pickAndSend(Peer peer) async {
    final res = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (res == null || res.files.isEmpty) return;
    final paths = res.files.map((f) => f.path).whereType<String>().toList();
    await _sendPaths(peer, paths);
  }

  Future<void> _sendText(Peer peer) async {
    final text = await _ask('ارسال متن به ${peer.name}', 'لینک یا هر متنی...', maxLines: 6);
    if (text == null || text.isEmpty) return;
    final pin = await _ensurePin(peer);
    if (pin == null) return;
    final ok = await s.sendText(peer, pin, text);
    if (!ok) _toast('ارسال نشد');
  }

  Future<Peer?> _pickPeer() {
    return showDialog<Peer>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('ارسال به کدام دستگاه؟'),
        children: [
          for (final peer in s.peers.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, peer),
              child: Text('${peer.name}  (${peer.ip})'),
            ),
        ],
      ),
    );
  }

  Future<void> _onDrop(List<String> paths) async {
    final files = paths.where((p) => File(p).existsSync()).toList();
    if (files.isEmpty) {
      _toast('فقط فایل قابل ارسال است');
      return;
    }
    if (s.peers.isEmpty) {
      _toast('دستگاهی پیدا نشده');
      return;
    }
    final peer = s.peers.length == 1 ? s.peers.values.first : await _pickPeer();
    if (peer == null) return;
    await _sendPaths(peer, files);
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final body = LayoutBuilder(builder: (context, box) {
          final left = <Widget>[
            if (s.startError != null)
              Panel(
                child: Text(s.startError!, style: TextStyle(color: cs.error)),
              ),
            _header(cs),
            _folderPanel(cs),
          ];
          final right = <Widget>[..._devices(cs), ..._transfers(cs)];
          if (box.maxWidth > 820) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 340, child: ListView(children: left)),
                  const SizedBox(width: 16),
                  Expanded(child: ListView(children: right)),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            children: [...left, ...right],
          );
        });

        Widget content = body;
        if (Platform.isWindows) {
          content = DropTarget(
            onDragEntered: (_) => setState(() => _dragging = true),
            onDragExited: (_) => setState(() => _dragging = false),
            onDragDone: (d) {
              setState(() => _dragging = false);
              _onDrop(d.files.map((f) => f.path).toList());
            },
            child: Stack(children: [
              Positioned.fill(child: body),
              if (_dragging)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      color: cs.primary.withValues(alpha: 0.18),
                      alignment: Alignment.center,
                      child: Panel(
                        padding: const EdgeInsets.all(28),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.file_download, size: 56, color: cs.primary),
                          const SizedBox(height: 8),
                          const Text('فایل‌ها را اینجا رها کنید تا ارسال شوند',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          );
        }

        return Scaffold(
          appBar: AppBar(
            scrolledUnderElevation: 0,
            centerTitle: false,
            title: Row(children: [
              Icon(Icons.swap_horiz_rounded, color: cs.primary),
              const SizedBox(width: 8),
              const Text('انتقال فایل', style: TextStyle(fontWeight: FontWeight.bold)),
            ]),
          ),
          body: content,
        );
      },
    );
  }

  Widget _header(ColorScheme cs) {
    final online = s.myIps.isNotEmpty;
    final onP = cs.onPrimary;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(20),
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [cs.primary, Color.alphaBlend(Colors.black.withValues(alpha: 0.28), cs.primary)],
        ),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Platform.isAndroid ? Icons.smartphone : Icons.computer, color: onP, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: onP, fontSize: 20, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              onPressed: _editName,
              icon: Icon(Icons.edit, color: onP.withValues(alpha: 0.85)),
            ),
          ]),
          Row(children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: online ? Colors.greenAccent : Colors.orangeAccent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(online ? 'آماده دریافت و ارسال' : 'به Wi-Fi وصل نیستید',
                style: TextStyle(color: onP)),
          ]),
          if (online) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final ip in s.myIps)
                ActionChip(
                  avatar: const Icon(Icons.copy, size: 14),
                  label: Text(ip),
                  onPressed: () => _copy(ip),
                ),
            ]),
          ],
          const SizedBox(height: 14),
          Text('رمز این دستگاه', style: TextStyle(color: onP.withValues(alpha: 0.85))),
          const SizedBox(height: 6),
          PinBoxes(pin: s.pin, fg: cs.primary, bg: onP),
        ],
      ),
    );
  }

  Widget _folderPanel(ColorScheme cs) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.folder_rounded, color: cs.primary),
            const SizedBox(width: 8),
            const Text('پوشه ذخیره', style: TextStyle(fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(s.saveDir,
                textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(
              onPressed: _chooseDir,
              icon: const Icon(Icons.drive_file_move_outlined),
              label: const Text('تغییر پوشه'),
            ),
            if (Platform.isWindows)
              OutlinedButton.icon(
                onPressed: _openDir,
                icon: const Icon(Icons.open_in_new),
                label: const Text('باز کردن'),
              ),
          ]),
        ],
      ),
    );
  }

  List<Widget> _devices(ColorScheme cs) {
    final peers = s.peers.values.toList();
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
            child: Text('دستگاه‌های نزدیک',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          TextButton.icon(
            onPressed: _addManual,
            icon: const Icon(Icons.add),
            label: const Text('افزودن با IP'),
          ),
        ]),
      ),
      if (peers.isEmpty)
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: Column(children: [
            const Radar(),
            const SizedBox(height: 8),
            const Text('در جستجوی دستگاه‌ها...',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              'هر دو دستگاه باید به یک Wi-Fi وصل باشند و برنامه روی هر دو باز باشد.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
      for (final peer in peers)
        Panel(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: cs.primaryContainer,
              child: Icon(
                peer.type == 'a'
                    ? Icons.smartphone
                    : peer.type == 'w'
                        ? Icons.computer
                        : Icons.devices,
                color: cs.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(peer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(peer.ip,
                      textDirection: TextDirection.ltr,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'ارسال متن',
              onPressed: () => _sendText(peer),
              icon: const Icon(Icons.chat_bubble_outline),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _pickAndSend(peer),
              icon: const Icon(Icons.upload_file),
              label: const Text('فایل'),
            ),
          ]),
        ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _transfers(ColorScheme cs) {
    final hasFinished = s.items.any((e) => e.state != TransferState.running);
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
            child: Text('انتقال‌ها',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          if (hasFinished)
            TextButton(onPressed: s.clearFinished, child: const Text('پاک کردن لیست')),
        ]),
      ),
      if (s.items.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('هنوز چیزی منتقل نشده.',
              style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      for (final it in s.items) it.text != null ? _textTile(it, cs) : _fileTile(it, cs),
    ];
  }

  Widget _textTile(TransferItem it, ColorScheme cs) {
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          backgroundColor: cs.secondaryContainer,
          child: Icon(Icons.notes, color: cs.onSecondaryContainer),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('متن ${it.isSend ? 'ارسالی به' : 'دریافتی از'} ${it.peerName}',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            SelectableText(it.text ?? ''),
          ]),
        ),
        IconButton(
          tooltip: 'کپی',
          onPressed: () => _copy(it.text ?? ''),
          icon: const Icon(Icons.copy),
        ),
      ]),
    );
  }

  Widget _fileTile(TransferItem it, ColorScheme cs) {
    final (icon, color) = fileKind(it.name);
    final running = it.state == TransferState.running;
    String status;
    if (running) {
      final eta = it.etaSeconds;
      status = '${it.isSend ? 'ارسال به' : 'دریافت از'} ${it.peerName}\n'
          '${fmtSize(it.done)} از ${fmtSize(it.total)}'
          '${it.bytesPerSec > 0 ? ' · ${fmtSpeed(it.bytesPerSec)}' : ''}'
          '${eta != null ? ' · ${fmtEta(eta)} مانده' : ''}';
    } else if (it.state == TransferState.done) {
      status = '${it.isSend ? 'ارسال شد به' : 'دریافت شد از'} ${it.peerName}'
          ' · ${fmtSize(it.total)}';
    } else {
      status = it.error ?? 'خطا';
    }
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(status,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: it.state == TransferState.error
                          ? cs.error
                          : cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          if (running)
            Text('${(it.progress * 100).round()}٪',
                style: const TextStyle(fontWeight: FontWeight.bold))
          else if (it.state == TransferState.done)
            const Icon(Icons.check_circle, color: Colors.green)
          else
            Icon(Icons.error, color: cs.error),
        ]),
        if (running)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: it.progress, minHeight: 8),
            ),
          ),
        if (!running &&
            !it.isSend &&
            it.state == TransferState.done &&
            it.savedPath != null &&
            Platform.isWindows)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () => _showInFolder(it.savedPath!),
              icon: const Icon(Icons.folder_open, size: 18),
              label: const Text('نمایش در پوشه'),
            ),
          ),
      ]),
    );
  }
}
