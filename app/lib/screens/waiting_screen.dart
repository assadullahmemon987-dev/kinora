import 'dart:async';
import 'package:flutter/material.dart';
import '../services/api.dart';
import '../services/i18n.dart';

/// Shown until the teacher lets the student in. Closes with true when admitted, false when not.
class WaitingScreen extends StatefulWidget {
  const WaitingScreen({super.key, required this.title, required this.ticket});
  final String title, ticket;
  @override
  State<WaitingScreen> createState() => _WaitingScreenState();
}

class _WaitingScreenState extends State<WaitingScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  Future<void> _check() async {
    final String state;
    try {
      state = await KinoraApi.waitingState(widget.ticket);
    } catch (_) {
      return; // Offline for a moment; keep waiting.
    }
    if (!mounted || state == 'waiting' || _timer == null) return;
    _timer?.cancel();
    _timer = null;
    Navigator.of(context).pop(state == 'admitted');
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 28),
            Text(tr('You are in the waiting room'), style: text.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(tr('Your teacher will let you in soon. Keep this screen open.'), textAlign: TextAlign.center),
            const SizedBox(height: 28),
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Leave'))),
          ]),
        ),
      ),
    );
  }
}
