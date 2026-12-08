import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';

/// Join link for a class, e.g. https://mehranphysics.duckdns.org/?class=916454638
Future<String> inviteLink(String code) async => '${await KinoraApi.serverUrl()}/?class=$code';

Future<String> inviteText(String title, String code) async =>
    'Join my class "$title" on Kinora:\n${await inviteLink(code)}\n'
    'Class code: $code\nLog in with the student ID and password I sent you.';

/// Shows the invite link with Copy and WhatsApp buttons.
Future<void> showInviteDialog(BuildContext context, String title, String code) async {
  final link = await inviteLink(code);
  final text = await inviteText(title, code);
  if (!context.mounted) return;
  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Invite students'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Students open this link in any browser (or type the code in the app). '
            'They still need their own student ID and password.'),
        const SizedBox(height: 12),
        SelectableText(link, style: const TextStyle(fontWeight: FontWeight.w600)),
      ]),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.copy),
          label: const Text('Copy link'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invite copied.')));
          },
        ),
        FilledButton.icon(
          icon: const Icon(Icons.chat),
          label: const Text('WhatsApp'),
          onPressed: () => launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'),
              mode: LaunchMode.externalApplication),
        ),
      ],
    ),
  );
}
