import 'package:flutter/material.dart';
import '../services/i18n.dart';

bool isImageName(String name) =>
    ['png', 'jpg', 'jpeg', 'gif', 'webp'].contains(name.split('.').last.toLowerCase());

/// Full-screen image with pinch / Ctrl+wheel zoom and drag to move.
class ImageViewer extends StatefulWidget {
  const ImageViewer({super.key, required this.url, required this.title});
  final String url, title;
  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  final _c = TransformationController();

  void _zoom(double f) {
    final s = (_c.value.getMaxScaleOnAxis() * f).clamp(1.0, 8.0);
    _c.value = Matrix4.identity()..scaleByDouble(s, s, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title),
        actions: [
          IconButton(tooltip: tr('Zoom in'), icon: const Icon(Icons.zoom_in), onPressed: () => _zoom(1.25)),
          IconButton(tooltip: tr('Zoom out'), icon: const Icon(Icons.zoom_out), onPressed: () => _zoom(0.8)),
          IconButton(tooltip: tr('Fit'), icon: const Icon(Icons.fit_screen), onPressed: () => _c.value = Matrix4.identity()),
        ],
      ),
      body: InteractiveViewer(
        transformationController: _c,
        minScale: 1,
        maxScale: 8,
        child: Center(child: Image.network(widget.url, fit: BoxFit.contain)),
      ),
    );
  }
}
