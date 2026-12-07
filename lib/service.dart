import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

const int kHttpPort = 48765;
const int kDiscoveryPort = 48766;

class Peer {
  final String id;
  String name;
  final String ip;
  final int port;
  final String type; // a = اندروید، w = ویندوز
  DateTime lastSeen;
  final bool manual;
  Peer({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    required this.lastSeen,
    this.type = '?',
    this.manual = false,
  });
}

enum TransferState { running, done, error }

class TransferItem {
  final String name;
  final bool isSend;
  final String peerName;
  int total;
  int done = 0;
  TransferState state = TransferState.running;
  String? error;
  String? savedPath;
  String? text;
  DateTime? ended;
  final DateTime started = DateTime.now();
  TransferItem({
    required this.name,
    required this.isSend,
    required this.peerName,
    required this.total,
  });
  double get progress => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);

  void end(TransferState st, {String? err}) {
    state = st;
    error = err;
    ended = DateTime.now();
  }

  double get bytesPerSec {
    final sec = (ended ?? DateTime.now()).difference(started).inMilliseconds / 1000.0;
    return sec <= 0.3 ? 0 : done / sec;
  }

  int? get etaSeconds {
    final b = bytesPerSec;
    if (b <= 0 || total <= 0) return null;
    return ((total - done) / b).round();
  }
}

class TransferService extends ChangeNotifier {
  late SharedPreferences _prefs;
  String id = '';
  String name = '';
  String pin = '';
  String saveDir = '';
  String? startError;
  List<String> myIps = [];
  final Map<String, Peer> peers = {};
  final List<TransferItem> items = [];
  Map<String, String> _peerPins = {};

  HttpServer? _server;
  RawDatagramSocket? _udp;
  Timer? _timer;
  int _beats = 0;
  int _active = 0;

  void _busyStart() {
    _active++;
    if (_active == 1) {
      try {
        WakelockPlus.enable().catchError((_) {});
      } catch (_) {}
    }
  }

  void _busyEnd() {
    if (_active > 0) _active--;
    if (_active == 0) {
      try {
        WakelockPlus.disable().catchError((_) {});
      } catch (_) {}
    }
  }

  String get _typeCode => Platform.isAndroid ? 'a' : 'w';
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final rnd = Random.secure();
    id = _prefs.getString('id') ?? '';
    if (id.isEmpty) {
      id = List.generate(8, (_) => rnd.nextInt(16).toRadixString(16)).join();
      await _prefs.setString('id', id);
    }
    pin = _prefs.getString('pin') ?? '';
    if (pin.isEmpty) {
      pin = (1000 + rnd.nextInt(9000)).toString();
      await _prefs.setString('pin', pin);
    }
    name = _prefs.getString('name') ?? _defaultName();
    saveDir = _prefs.getString('saveDir') ?? _defaultDir();
    final raw = _prefs.getString('peerPins');
    if (raw != null) {
      try {
        _peerPins = Map<String, String>.from(jsonDecode(raw) as Map);
      } catch (_) {}
    }
    await refreshIps();
    await _startServer();
    await _startDiscovery();
  }

  String _defaultName() {
    if (Platform.isAndroid) return 'گوشی';
    if (Platform.isWindows) return Platform.localHostname;
    return 'دستگاه';
  }

  String _defaultDir() {
    if (Platform.isAndroid) return '/storage/emulated/0/Download/FileTransfer';
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'] ?? 'C:\\';
      return '$home\\Downloads\\FileTransfer';
    }
    return p.join(Directory.current.path, 'FileTransfer');
  }

  Future<void> setName(String v) async {
    name = v.trim().isEmpty ? name : v.trim();
    await _prefs.setString('name', name);
    notifyListeners();
  }

  Future<void> setSaveDir(String v) async {
    saveDir = v;
    await _prefs.setString('saveDir', v);
    notifyListeners();
  }

  // ---------------- server ----------------

  Future<void> _startServer() async {
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, kHttpPort);
      _server!.listen(_handle, onError: (_) {});
    } catch (e) {
      startError = 'پورت $kHttpPort در دسترس نیست (شاید برنامه دوبار باز شده): $e';
    }
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/info') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'id': id, 'name': name, 'type': _typeCode}));
        await req.response.close();
      } else if (req.method == 'POST' && path == '/check') {
        req.response.statusCode = req.headers.value('x-pin') == pin ? 200 : 403;
        await req.response.close();
      } else if (req.method == 'POST' && path == '/text') {
        await _receiveText(req);
      } else if (req.method == 'POST' && path == '/send') {
        await _receive(req);
      } else {
        req.response.statusCode = 404;
        await req.response.close();
      }
    } catch (_) {
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _receive(HttpRequest req) async {
    final h = req.headers;
    if (h.value('x-pin') != pin) {
      req.response.statusCode = 403;
      await req.response.close();
      return;
    }
    final fileName = _safeName(Uri.decodeComponent(h.value('x-name') ?? 'file'));
    final sender = Uri.decodeComponent(h.value('x-sender') ?? 'ناشناس');
    final item = TransferItem(
      name: fileName,
      isSend: false,
      peerName: sender,
      total: req.contentLength,
    );
    items.insert(0, item);
    notifyListeners();
    _busyStart();
    File? file;
    try {
      final dir = Directory(saveDir);
      if (!await dir.exists()) await dir.create(recursive: true);
      file = File(_uniquePath(saveDir, fileName));
      final sink = file.openWrite();
      await sink.addStream(req.map((chunk) {
        item.done += chunk.length;
        _tick();
        return chunk;
      }));
      await sink.close();
      item.end(TransferState.done);
      item.savedPath = file.path;
      req.response.statusCode = 200;
      await req.response.close();
    } catch (e) {
      item.end(TransferState.error, err: 'ذخیره نشد: $e');
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      try {
        req.response.statusCode = 500;
        req.response.write('$e');
        await req.response.close();
      } catch (_) {}
    } finally {
      _busyEnd();
    }
    notifyListeners();
  }

  Future<void> _receiveText(HttpRequest req) async {
    if (req.headers.value('x-pin') != pin) {
      req.response.statusCode = 403;
      await req.response.close();
      return;
    }
    if (req.contentLength > 1000000) {
      req.response.statusCode = 413;
      await req.response.close();
      return;
    }
    final text = await utf8.decoder.bind(req).join();
    final sender = Uri.decodeComponent(req.headers.value('x-sender') ?? 'ناشناس');
    final item = TransferItem(name: 'متن', isSend: false, peerName: sender, total: text.length);
    item.text = text;
    item.end(TransferState.done);
    items.insert(0, item);
    req.response.statusCode = 200;
    await req.response.close();
    notifyListeners();
  }

  String _safeName(String n) {
    var s = p.basename(n.replaceAll('\\', '/'));
    s = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
    if (s.isEmpty || s == '.' || s == '..') s = 'file';
    return s;
  }

  String _uniquePath(String dir, String fileName) {
    final first = p.join(dir, fileName);
    if (!File(first).existsSync()) return first;
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var i = 1;
    while (File(p.join(dir, '$base ($i)$ext')).existsSync()) {
      i++;
    }
    return p.join(dir, '$base ($i)$ext');
  }

  void _tick() {
    final now = DateTime.now();
    if (now.difference(_lastNotify).inMilliseconds > 150) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  // ---------------- discovery ----------------

  Future<void> _startDiscovery() async {
    try {
      final s = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        kDiscoveryPort,
        reuseAddress: true,
      );
      s.broadcastEnabled = true;
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? d = s.receive();
        while (d != null) {
          _onDatagram(d);
          d = s.receive();
        }
      });
      _udp = s;
    } catch (e) {
      startError = 'پیدا کردن خودکار دستگاه‌ها کار نکرد (می‌توانید با IP وصل شوید): $e';
    }
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _beat());
    _beat();
  }

  void _onDatagram(Datagram d) {
    try {
      final parts = utf8.decode(d.data).split('|');
      if (parts.length < 4 || parts[0] != 'FT1') return;
      if (parts[1] == id) return;
      final ip = d.address.address;
      final peerName = Uri.decodeComponent(parts[2]);
      final port = int.tryParse(parts[3]) ?? kHttpPort;
      final type = parts.length > 4 ? parts[4] : '?';
      final old = peers[ip];
      if (old == null) {
        peers[ip] = Peer(
          id: parts[1],
          name: peerName,
          ip: ip,
          port: port,
          type: type,
          lastSeen: DateTime.now(),
        );
        notifyListeners();
      } else {
        old.lastSeen = DateTime.now();
        if (old.name != peerName) {
          old.name = peerName;
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> _beat() async {
    if (_beats++ % 5 == 0) await refreshIps();
    final now = DateTime.now();
    final stale = peers.entries
        .where((e) => !e.value.manual && now.difference(e.value.lastSeen).inSeconds > 8)
        .map((e) => e.key)
        .toList();
    for (final k in stale) {
      peers.remove(k);
    }
    if (stale.isNotEmpty) notifyListeners();
    final s = _udp;
    if (s == null) return;
    final data = utf8.encode('FT1|$id|${Uri.encodeComponent(name)}|$kHttpPort|$_typeCode');
    final targets = <String>{'255.255.255.255'};
    for (final ip in myIps) {
      final a = ip.split('.');
      if (a.length == 4) targets.add('${a[0]}.${a[1]}.${a[2]}.255');
    }
    for (final t in targets) {
      try {
        s.send(data, InternetAddress(t), kDiscoveryPort);
      } catch (_) {}
    }
  }

  Future<void> refreshIps() async {
    try {
      final list = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final ips = <String>[];
      for (final i in list) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.address.startsWith('169.254')) ips.add(a.address);
        }
      }
      if (!listEquals(ips, myIps)) {
        myIps = ips;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<String?> addManual(String ip) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await c.getUrl(Uri.parse('http://$ip:$kHttpPort/info'));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      final m = jsonDecode(body) as Map<String, dynamic>;
      peers[ip] = Peer(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? ip).toString(),
        ip: ip,
        port: kHttpPort,
        type: (m['type'] ?? '?').toString(),
        lastSeen: DateTime.now(),
        manual: true,
      );
      notifyListeners();
      return null;
    } catch (_) {
      return 'اتصال برقرار نشد';
    } finally {
      c.close(force: true);
    }
  }

  // ---------------- sending ----------------

  String _k(Peer peer) => peer.id.isNotEmpty ? peer.id : peer.ip;

  String? savedPin(Peer peer) => _peerPins[_k(peer)];

  Future<void> savePin(Peer peer, String? value) async {
    if (value == null) {
      _peerPins.remove(_k(peer));
    } else {
      _peerPins[_k(peer)] = value;
    }
    await _prefs.setString('peerPins', jsonEncode(_peerPins));
  }

  /// 200 = رمز درست، 403 = رمز اشتباه، -1 = اتصال ناموفق
  Future<int> checkPin(Peer peer, String value) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await c.postUrl(Uri.parse('http://${peer.ip}:${peer.port}/check'));
      req.headers.set('x-pin', value);
      req.contentLength = 0;
      final res = await req.close();
      await res.drain();
      return res.statusCode;
    } catch (_) {
      return -1;
    } finally {
      c.close(force: true);
    }
  }

  Future<bool> sendFile(Peer peer, String pinValue, File file) async {
    final fileName = p.basename(file.path);
    final len = await file.length();
    final item = TransferItem(name: fileName, isSend: true, peerName: peer.name, total: len);
    items.insert(0, item);
    notifyListeners();
    _busyStart();
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await c.postUrl(Uri.parse('http://${peer.ip}:${peer.port}/send'));
      req.headers.set('x-pin', pinValue);
      req.headers.set('x-name', Uri.encodeComponent(fileName));
      req.headers.set('x-sender', Uri.encodeComponent(name));
      req.headers.contentType = ContentType.binary;
      req.contentLength = len;
      req.bufferOutput = false;
      await req.addStream(file.openRead().map((chunk) {
        item.done += chunk.length;
        _tick();
        return chunk;
      }));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode == 200) {
        item.done = len;
        item.end(TransferState.done);
        notifyListeners();
        return true;
      }
      item.end(TransferState.error,
          err: res.statusCode == 403 ? 'رمز اشتباه است' : 'خطا ${res.statusCode}: $body');
      notifyListeners();
      return false;
    } catch (e) {
      item.end(TransferState.error, err: 'ارسال نشد: $e');
      notifyListeners();
      return false;
    } finally {
      _busyEnd();
      c.close(force: true);
    }
  }

  Future<bool> sendText(Peer peer, String pinValue, String text) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final data = utf8.encode(text);
      final req = await c.postUrl(Uri.parse('http://${peer.ip}:${peer.port}/text'));
      req.headers.set('x-pin', pinValue);
      req.headers.set('x-sender', Uri.encodeComponent(name));
      req.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
      req.contentLength = data.length;
      req.add(data);
      final res = await req.close();
      await res.drain();
      if (res.statusCode != 200) return false;
      final item = TransferItem(name: 'متن', isSend: true, peerName: peer.name, total: text.length);
      item.text = text;
      item.end(TransferState.done);
      items.insert(0, item);
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  void clearFinished() {
    items.removeWhere((e) => e.state != TransferState.running);
    notifyListeners();
  }
}
