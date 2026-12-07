import 'package:flutter/material.dart';

String fmtSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String fmtSpeed(double bps) => '${fmtSize(bps.round())}/s';

String fmtEta(int sec) {
  if (sec < 60) return '$sec ثانیه';
  if (sec < 3600) return '${sec ~/ 60} دقیقه';
  return '${sec ~/ 3600} ساعت';
}

(IconData, Color) fileKind(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  switch (ext) {
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'gif':
    case 'webp':
    case 'bmp':
    case 'heic':
      return (Icons.image, Colors.purple);
    case 'mp4':
    case 'mkv':
    case 'avi':
    case 'mov':
    case 'webm':
      return (Icons.movie, Colors.red);
    case 'mp3':
    case 'wav':
    case 'm4a':
    case 'ogg':
    case 'flac':
      return (Icons.audiotrack, Colors.orange);
    case 'pdf':
      return (Icons.picture_as_pdf, Colors.redAccent);
    case 'doc':
    case 'docx':
    case 'txt':
      return (Icons.description, Colors.blue);
    case 'xls':
    case 'xlsx':
    case 'csv':
      return (Icons.table_chart, Colors.green);
    case 'zip':
    case 'rar':
    case '7z':
      return (Icons.folder_zip, Colors.amber);
    case 'apk':
      return (Icons.android, Colors.green);
    case 'exe':
    case 'msi':
      return (Icons.settings_applications, Colors.blueGrey);
    default:
      return (Icons.insert_drive_file, Colors.grey);
  }
}

class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: padding,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: child,
    );
  }
}

class PinBoxes extends StatelessWidget {
  final String pin;
  final Color fg;
  final Color bg;
  const PinBoxes({super.key, required this.pin, required this.fg, required this.bg});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        for (final ch in pin.split(''))
          Container(
            width: 40,
            height: 50,
            margin: const EdgeInsets.only(right: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
            child: Text(ch,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: fg)),
          ),
      ],
    );
  }
}

class Radar extends StatefulWidget {
  const Radar({super.key});
  @override
  State<Radar> createState() => _RadarState();
}

class _RadarState extends State<Radar> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 130,
      height: 130,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          painter: _RadarPainter(_c.value, color),
          child: Center(child: Icon(Icons.wifi_tethering, size: 38, color: color)),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double t;
  final Color color;
  _RadarPainter(this.t, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.width / 2;
    for (var i = 0; i < 3; i++) {
      final v = (t + i / 3) % 1.0;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: (1 - v) * 0.5);
      canvas.drawCircle(c, maxR * v, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) => old.t != t || old.color != color;
}
