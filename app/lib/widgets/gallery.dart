import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import '../theme.dart';
import '../services/i18n.dart';

VideoTrack? cameraOf(Participant? p) {
  if (p == null) return null;
  for (final pub in p.videoTrackPublications) {
    if (pub.source == TrackSource.camera && !pub.muted && pub.track is VideoTrack) return pub.track as VideoTrack;
  }
  return null;
}

/// Everyone in equal tiles, with a border around whoever is talking.
/// Shown in pages so a phone never has to play 100 videos.
class Gallery extends StatefulWidget {
  const Gallery({super.key, required this.people, required this.meIdentity, this.onTap});
  final List<Participant> people;
  final String? meIdentity;
  final void Function(Participant)? onTap;
  @override
  State<Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<Gallery> {
  int _page = 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final perPage = c.maxWidth >= 700 ? 12 : 6;
        final pages = ((widget.people.length - 1) ~/ perPage) + 1;
        final page = _page.clamp(0, pages - 1);
        final shown = widget.people.skip(page * perPage).take(perPage).toList();
        // The column count that makes the 16:9 tiles largest.
        var cols = 1;
        var best = 0.0;
        for (var n = 1; n <= shown.length; n++) {
          final rows = (shown.length / n).ceil();
          final w = [(c.maxWidth - 16) / n, (c.maxHeight - 60) / rows * 16 / 9].reduce((a, b) => a < b ? a : b);
          if (w > best) {
            best = w;
            cols = n;
          }
        }
        return Column(children: [
          Expanded(
            child: Center(
              child: SizedBox(
                width: best * cols,
                child: Wrap(alignment: WrapAlignment.center, children: [
                  for (final p in shown)
                    SizedBox(key: ValueKey(p.identity), width: best - 0.01, height: best * 9 / 16, child: Padding(padding: const EdgeInsets.all(4), child: _tile(p))),
                ]),
              ),
            ),
          ),
          if (pages > 1)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(color: Colors.white, icon: const Icon(Icons.chevron_left), onPressed: page > 0 ? () => setState(() => _page = page - 1) : null),
              Text('${page + 1} / $pages', style: const TextStyle(color: Colors.white)),
              IconButton(color: Colors.white, icon: const Icon(Icons.chevron_right), onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null),
            ]),
        ]);
      });

  Widget _tile(Participant p) {
    final cam = cameraOf(p);
    final name = p.identity == widget.meIdentity ? tr('{0} (me)', [p.name]) : p.name;
    return GestureDetector(
      onTap: widget.onTap == null ? null : () => widget.onTap!(p),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: const Color(0xFF2C3435), borderRadius: BorderRadius.circular(12)),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.isSpeaking ? KinoraColors.coral : Colors.transparent, width: 3),
        ),
        child: Stack(fit: StackFit.expand, children: [
          if (cam != null)
            VideoTrackRenderer(cam, fit: VideoViewFit.cover)
          else
            Center(
              child: CircleAvatar(
                radius: 26,
                backgroundColor: KinoraColors.teal,
                foregroundColor: Colors.white,
                child: Text(p.name.isEmpty ? '?' : p.name[0].toUpperCase(), style: const TextStyle(fontSize: 22)),
              ),
            ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 6,
            child: Row(children: [
              Icon(p.isMicrophoneEnabled() ? Icons.mic : Icons.mic_off, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Flexible(
                child: Text(name,
                    overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)])),
              ),
              if (p.connectionQuality == ConnectionQuality.poor || p.connectionQuality == ConnectionQuality.lost) ...[
                const SizedBox(width: 4),
                const Icon(Icons.signal_wifi_bad, size: 14, color: KinoraColors.coral),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
