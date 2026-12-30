import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import '../platform.dart';
import '../services/class_session.dart';
import '../services/i18n.dart';

/// Choose the microphone, speaker and camera, and turn on data saving.
Future<void> showDeviceSettings(BuildContext context, ClassSession s) async {
  List<MediaDevice> devices = [];
  try {
    devices = await Hardware.instance.enumerateDevices();
  } catch (_) {
    // No permission yet: only the other settings are shown.
  }
  if (!context.mounted) return;
  // Browsers hide the names (and IDs) until the microphone or camera was allowed once.
  List<MediaDevice> of(String kind) => devices.where((d) => d.kind == kind && d.deviceId.isNotEmpty).toList();
  final room = s.room;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
      Widget pick(String label, String kind, String? current, Future<void> Function(MediaDevice) choose) {
        final list = of(kind);
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: DropdownButtonFormField<String>(
            initialValue: list.any((d) => d.deviceId == current) ? current : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [
              for (final d in {for (final d in list) d.deviceId: d}.values)
                DropdownMenuItem(value: d.deviceId, child: Text(d.label.isEmpty ? label : d.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) async {
              try {
                await choose(list.firstWhere((d) => d.deviceId == id));
              } catch (_) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('That device could not be used.'))));
                }
              }
            },
          ),
        );
      }

      return AlertDialog(
        title: Text(tr('Sound, camera and data')),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // Android picks the microphone that belongs to the chosen speaker or headset.
              if (!isAndroidApp) pick(tr('Microphone'), 'audioinput', room.selectedAudioInputDeviceId, room.setAudioInputDevice),
              pick(tr('Speaker'), 'audiooutput', room.selectedAudioOutputDeviceId, room.setAudioOutputDevice),
              pick(tr('Camera'), 'videoinput', room.selectedVideoInputDeviceId, room.setVideoInputDevice),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Save data')),
                subtitle: Text(tr('Hides camera videos. You still hear everyone and see shared screens.')),
                value: s.lowData,
                onChanged: (v) {
                  s.setLowData(v);
                  setLocal(() {});
                },
              ),
            ]),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done')))],
      );
    }),
  );
}
