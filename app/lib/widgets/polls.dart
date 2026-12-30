import 'package:flutter/material.dart';
import '../services/class_tools.dart';
import '../theme.dart';
import '../services/i18n.dart';

/// Teacher and co-teachers: write a poll or quiz question.
Future<void> showNewPoll(BuildContext context, ClassTools tools) =>
    showDialog(context: context, builder: (_) => _NewPoll(tools: tools));

class _NewPoll extends StatefulWidget {
  const _NewPoll({required this.tools});
  final ClassTools tools;
  @override
  State<_NewPoll> createState() => _NewPollState();
}

class _NewPollState extends State<_NewPoll> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _quiz = false, _multi = false;
  int? _correct;
  String? _error;

  void _preset(List<String> values) => setState(() {
        while (_options.length < values.length) {
          _options.add(TextEditingController());
        }
        while (_options.length > values.length) {
          _options.removeLast();
        }
        for (var i = 0; i < values.length; i++) {
          _options[i].text = values[i];
        }
        _correct = null;
      });

  void _start() {
    // Keep the right answer pointing at the same option after empty ones are dropped.
    final filled = [for (var i = 0; i < _options.length; i++) if (_options[i].text.trim().isNotEmpty) i];
    final correct = _quiz && _correct != null ? filled.indexOf(_correct!) : null;
    if (_question.text.trim().isEmpty) return setState(() => _error = tr('Write a question.'));
    if (filled.length < 2) return setState(() => _error = tr('Write at least two answers.'));
    if (_quiz && (correct == null || correct < 0)) return setState(() => _error = tr('Tap the circle next to the right answer.'));
    widget.tools.startPoll(_question.text.trim(), [for (final i in filled) _options[i].text.trim()],
        multi: !_quiz && _multi, correct: correct);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Ask the class')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(tr('Poll'))),
                  ButtonSegment(value: true, label: Text(tr('Quiz'))),
                ],
                selected: {_quiz},
                onSelectionChanged: (v) => setState(() => _quiz = v.first),
              ),
              const SizedBox(height: 14),
              TextField(controller: _question, maxLength: 300, maxLines: null, decoration: InputDecoration(labelText: tr('Question'))),
              Wrap(spacing: 8, children: [
                ActionChip(label: const Text('A B C D'), onPressed: () => _preset(['A', 'B', 'C', 'D'])),
                ActionChip(label: Text(tr('Yes / No')), onPressed: () => _preset([tr('Yes'), tr('No')])),
                ActionChip(label: Text(tr('True / False')), onPressed: () => _preset([tr('True'), tr('False')])),
              ]),
              for (var i = 0; i < _options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    if (_quiz)
                      IconButton(
                        tooltip: tr('Right answer'),
                        icon: Icon(_correct == i ? Icons.check_circle : Icons.circle_outlined, color: _correct == i ? Colors.green : null),
                        onPressed: () => setState(() => _correct = i),
                      ),
                    Expanded(
                      child: TextField(
                        controller: _options[i],
                        decoration: InputDecoration(labelText: tr('Answer {0}', [i + 1]), isDense: true),
                      ),
                    ),
                    if (_options.length > 2)
                      IconButton(
                        tooltip: tr('Remove answer'),
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          _options.removeAt(i);
                          _correct = null;
                        }),
                      ),
                  ]),
                ),
              if (_options.length < 8)
                TextButton.icon(
                  onPressed: () => setState(() => _options.add(TextEditingController())),
                  icon: const Icon(Icons.add),
                  label: Text(tr('Add answer')),
                ),
              if (!_quiz)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Students may choose more than one')),
                  value: _multi,
                  onChanged: (v) => setState(() => _multi = v),
                ),
              if (_error != null) Text(_error!, style: const TextStyle(color: KinoraColors.coral)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: _start, child: Text(tr('Start'))),
        ],
      );
}

/// One poll: answer it (students), follow the votes (teacher), or read the shared results.
class PollCard extends StatefulWidget {
  const PollCard({super.key, required this.tools, required this.poll, this.names = const {}, this.voters = 0});
  final ClassTools tools;
  final Poll poll;

  /// Identity to name, so the teacher sees who answered what.
  final Map<String, String> names;

  /// How many students could vote.
  final int voters;
  @override
  State<PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<PollCard> {
  final Set<int> _picked = {};

  @override
  Widget build(BuildContext context) {
    final p = widget.poll;
    final text = Theme.of(context).textTheme;
    final canVote = !p.mine && p.open && p.myVote == null;
    final counts = p.mine ? p.counts : p.sharedCounts;
    final total = p.mine ? p.votes.length : p.sharedTotal;
    return Card(
      margin: const EdgeInsets.all(8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.question, style: text.titleMedium),
          const SizedBox(height: 8),
          for (var i = 0; i < p.options.length; i++)
            if (canVote)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(p.multi
                    ? (_picked.contains(i) ? Icons.check_box : Icons.check_box_outline_blank)
                    : (_picked.contains(i) ? Icons.radio_button_checked : Icons.radio_button_off)),
                title: Text(p.options[i]),
                onTap: () => setState(() {
                  if (!p.multi) _picked.clear();
                  _picked.contains(i) ? _picked.remove(i) : _picked.add(i);
                }),
              )
            else
              _result(p, i, counts, total),
          const SizedBox(height: 6),
          if (canVote)
            FilledButton(
              onPressed: _picked.isEmpty ? null : () => widget.tools.vote(p, _picked.toList(), widget.tools.pollOwner[p.id]!),
              child: Text(tr('Send answer')),
            )
          else if (p.mine) ...[
            Text(tr('{0} of {1} answered', [p.votes.length, widget.voters])),
            if (p.open)
              Wrap(spacing: 8, children: [
                TextButton(onPressed: () => widget.tools.endPoll(p, share: false), child: Text(tr('End'))),
                FilledButton(onPressed: () => widget.tools.endPoll(p, share: true), child: Text(tr('End and share results'))),
              ])
            else if (p.sharedCounts == null)
              TextButton(onPressed: () => widget.tools.endPoll(p, share: true), child: Text(tr('Share results with the class'))),
            if (p.votes.isNotEmpty) TextButton(onPressed: _showVotes, child: Text(tr('Who answered what'))),
          ] else
            Text(p.sharedCounts != null
                ? tr('{0} answered', [total])
                : p.myVote != null
                    ? tr('Answer sent.')
                    : tr('This question is closed.')),
        ]),
      ),
    );
  }

  Widget _result(Poll p, int i, List<int>? counts, int total) {
    final share = counts == null || total == 0 ? 0.0 : counts[i] / total;
    final right = p.correct == i;
    final mine = p.myVote?.contains(i) ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (right) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.check_circle, size: 18, color: Colors.green)),
          Expanded(child: Text(mine ? tr('{0} (your answer)', [p.options[i]]) : p.options[i], style: TextStyle(fontWeight: mine || right ? FontWeight.w700 : null))),
          if (counts != null) Text('${counts[i]} (${(share * 100).round()}%)'),
        ]),
        if (counts != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: LinearProgressIndicator(value: share, minHeight: 8, color: right ? Colors.green : KinoraColors.tealLight, borderRadius: BorderRadius.circular(4)),
          ),
      ]),
    );
  }

  void _showVotes() {
    final p = widget.poll;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.question),
        content: SizedBox(
          width: 380,
          child: ListView(shrinkWrap: true, children: [
            for (final v in p.votes.entries)
              ListTile(
                dense: true,
                leading: p.correct == null
                    ? null
                    : Icon(v.value.contains(p.correct) ? Icons.check_circle : Icons.cancel,
                        color: v.value.contains(p.correct) ? Colors.green : KinoraColors.coral),
                title: Text(widget.names[v.key] ?? tr('Left the class')),
                subtitle: Text(v.value.map((i) => p.options[i]).join(', ')),
              ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close')))],
      ),
    );
  }
}
