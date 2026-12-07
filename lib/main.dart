import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final service = TransferService();
  await service.init();
  runApp(App(service: service));
}

class App extends StatelessWidget {
  final TransferService service;
  const App({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'انتقال فایل',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: HomePage(service: service),
    );
  }
}

String fmtSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

class HomePage extends StatefulWidget {
  final TransferService service;
  const HomePage({super.key, required this.service});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  TransferService get s => widget.service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePermission());
  }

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
      {String initial = '', TextInputType? type, int? maxLength}) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: type,
          maxLength: maxLength,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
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
    final d = await FilePicker.platform.getDirectoryPath(dialogTitle: 'پوشه ذخیره را انتخاب کنید');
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

  Future<void> _send(Peer peer) async {
    final res = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (res == null || res.files.isEmpty) return;
    String? pin = s.savedPin(peer);
    var ok = false;
    for (var i = 0; i < 3 && !ok; i++) {
      pin ??= await _ask('رمز ${peer.name}', 'رمز ۴ رقمی روی صفحه دستگاه مقابل',
          type: TextInputType.number, maxLength: 4);
      if (pin == null || pin.isEmpty) return;
      final code = await s.checkPin(peer, pin);
      if (code == 200) {
        await s.savePin(peer, pin);
        ok = true;
      } else if (code == 403) {
        await s.savePin(peer, null);
        pin = null;
        _toast('رمز اشتباه است');
      } else {
        _toast('اتصال به ${peer.name} برقرار نشد');
        return;
      }
    }
    if (!ok || pin == null) return;
    for (final f in res.files) {
      final path = f.path;
      if (path == null) continue;
      await s.sendFile(peer, pin, File(path));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        final peers = s.peers.values.toList();
        return Scaffold(
          appBar: AppBar(title: const Text('انتقال فایل')),
          body: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (s.startError != null)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(s.startError!),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(s.name,
                              style: Theme.of(context).textTheme.titleMedium),
                        ),
                        IconButton(
                            onPressed: _editName, icon: const Icon(Icons.edit_outlined)),
                      ]),
                      Text(s.myIps.isEmpty
                          ? 'به Wi-Fi وصل نیستید'
                          : 'IP: ${s.myIps.join(' ، ')}'),
                      const SizedBox(height: 8),
                      Row(children: [
                        const Text('رمز این دستگاه: '),
                        Text(s.pin,
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.bold, letterSpacing: 4)),
                      ]),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('پوشه ذخیره فایل‌های دریافتی'),
                      const SizedBox(height: 4),
                      SelectableText(s.saveDir, textDirection: TextDirection.ltr),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        FilledButton.tonalIcon(
                          onPressed: _chooseDir,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('تغییر پوشه'),
                        ),
                        if (Platform.isWindows)
                          OutlinedButton.icon(
                            onPressed: _openDir,
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('باز کردن پوشه'),
                          ),
                      ]),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: Text('دستگاه‌های نزدیک',
                        style: Theme.of(context).textTheme.titleMedium)),
                TextButton.icon(
                  onPressed: _addManual,
                  icon: const Icon(Icons.add),
                  label: const Text('افزودن با IP'),
                ),
              ]),
              if (peers.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                      'دستگاهی پیدا نشد. هر دو دستگاه باید به یک Wi-Fi وصل باشند و برنامه روی هر دو باز باشد.'),
                ),
              for (final peer in peers)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.devices),
                    title: Text(peer.name),
                    subtitle: Text(peer.ip, textDirection: TextDirection.ltr),
                    trailing: FilledButton.icon(
                      onPressed: () => _send(peer),
                      icon: const Icon(Icons.send),
                      label: const Text('ارسال'),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: Text('انتقال‌ها',
                        style: Theme.of(context).textTheme.titleMedium)),
                if (s.items.any((e) => e.state != TransferState.running))
                  TextButton(onPressed: s.clearFinished, child: const Text('پاک کردن لیست')),
              ]),
              for (final it in s.items) _itemTile(it),
            ],
          ),
        );
      },
    );
  }

  Widget _itemTile(TransferItem it) {
    final status = switch (it.state) {
      TransferState.running => '${fmtSize(it.done)} از ${fmtSize(it.total)}',
      TransferState.done => it.isSend ? 'ارسال شد' : 'ذخیره شد',
      TransferState.error => it.error ?? 'خطا',
    };
    return Card(
      child: ListTile(
        leading: Icon(it.isSend ? Icons.upload : Icons.download,
            color: it.state == TransferState.error ? Colors.red : null),
        title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${it.isSend ? 'به' : 'از'} ${it.peerName} · $status',
                maxLines: 2, overflow: TextOverflow.ellipsis),
            if (it.state == TransferState.running)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: LinearProgressIndicator(value: it.progress),
              ),
            if (it.state == TransferState.done && !it.isSend && it.savedPath != null)
              Text(it.savedPath!,
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
