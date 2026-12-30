import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/i18n.dart';

/// Join link for a class, e.g. https://mehranphysics.duckdns.org/?class=916454638
Future<String> inviteLink(String code) async => '${await KinoraApi.serverUrl()}/?class=$code';

Future<String> inviteText(String title, String code) async =>
    tr('Join my class "{0}" on Kinora:\n{1}\nClass code: {2}\nLog in with the student ID and password I sent you.', [title, await inviteLink(code), code]);

/// Shows the invite link with Copy and WhatsApp buttons.
Future<void> showInviteDialog(BuildContext context, String title, String code) async {
  final link = await inviteLink(code);
  final text = await inviteText(title, code);
  if (!context.mounted) return;
  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Invite students')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Students open this link in any browser (or type the code in the app). '
            'They still need their own student ID and password.')),
        const SizedBox(height: 12),
        SelectableText(link, style: const TextStyle(fontWeight: FontWeight.w600)),
      ]),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.copy),
          label: Text(tr('Copy link')),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Invite copied.'))));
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
