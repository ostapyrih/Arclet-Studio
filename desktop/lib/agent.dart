import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

/// Questions on the screen now, by number.
final _asked = <int, Route<bool>>{};

/// Asks the person about [question] of an agent. No button has the focus: a key
/// pressed for something else must not answer.
Future<bool> askAgent(
  BuildContext context,
  Studio studio,
  Json question,
) async {
  final Json params = question['params'];
  final about =
      (question['method'] == 'git.publish'
          ? '${params['owner'] == null ? '' : '${params['owner']}/'}${params['name']} '
                '(${studio.t(params['private'] == false ? 'ghPublic' : 'ghPrivate')})'
          : null) ??
      params['source'] ??
      params['message'] ??
      (params['paths'] as List?)?.join(', ') ??
      params['path'] ??
      (question['method'] == 'git.push' ? studio.remoteUrl : null) ??
      (params['name'] is String && question['method'].startsWith('tools.')
          ? studio.t('tool.${params['name']}')
          : params['name']) ??
      params['version'] ??
      params['id'] ??
      params['port'] ??
      params['pair'] ??
      params['url'] ??
      '';
  final route = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(studio.t('askAgent', [question['agent']])),
      content: SizedBox(
        width: 420,
        child: Text(studio.t('ask.${question['method']}', [about])),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(studio.t('askRefuse')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(studio.t('askAllow')),
        ),
      ],
    ),
  );
  final int number = question['question'];
  _asked[number] = route;
  try {
    return await Navigator.of(context, rootNavigator: true).push(route) ??
        false;
  } finally {
    _asked.remove(number);
  }
}

void withdrawQuestion(BuildContext context, int number) {
  final route = _asked[number];
  if (route != null && route.isActive) {
    Navigator.of(context, rootNavigator: true).removeRoute(route);
  }
}

/// Shows that an agent is in the project, with the way to send it away.
class AgentChip extends StatelessWidget {
  final Studio studio;
  final bool wide;
  final VoidCallback setup;
  const AgentChip(
    this.studio, {
    super.key,
    required this.wide,
    required this.setup,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.c, here = studio.agents;
    if (here.isEmpty && studio.agentsAllowed) return const SizedBox();
    return PopupMenuButton<void>(
      tooltip: here.isEmpty
          ? context.t('agentsOff')
          : context.t('agentsNow', [here.join(', ')]),
      itemBuilder: (_) => [
        PopupMenuItem(
          onTap: () => studio.allowAgents(here.isEmpty),
          child: Text(
            context.t(here.isEmpty ? 'agentAllow' : 'agentDisconnect'),
          ),
        ),
        PopupMenuItem(onTap: setup, child: Text(context.t('agents'))),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.smart_toy_outlined,
              size: 19,
              color: here.isEmpty ? c.muted : c.mint,
            ),
            if (wide && here.isNotEmpty) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  here.toSet().join(', '),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: c.mint),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class AgentSection extends StatelessWidget {
  final Studio studio;
  const AgentSection(this.studio, {super.key});

  Future<void> _setup(BuildContext context) async {
    final Json setup;
    try {
      setup = await studio.agentSetup();
    } catch (e) {
      studio.failure(e);
      return;
    }
    if (!context.mounted) return;
    String lines(String client) =>
        'cd "${setup['folder']}"\n$client mcp add arclet -- ${setup['command']}';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(studio.t('agentSetup')),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(studio.t('agentTerminal')),
                CopyBox(studio, 'Claude Code', lines('claude')),
                CopyBox(studio, 'Codex', lines('codex')),
                const SizedBox(height: 18),
                Text(studio.t('agentOtherText')),
                CopyBox(studio, studio.t('agentOther'), setup['config']),
                const SizedBox(height: 18),
                Text(studio.t('agentGuideText'), style: ctx.small),
                GuideButton(studio),
                const SizedBox(height: 18),
                Text(studio.t('agentSafe'), style: ctx.small),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(studio.t('done')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final here = studio.agents, allowed = studio.agentsAllowed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.t('agentsText'), style: context.small),
        if (!allowed || here.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              allowed
                  ? context.t('agentsNow', [here.join(', ')])
                  : context.t('agentsOff'),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: studio.project == null ? null : () => _setup(context),
              icon: const Icon(Icons.smart_toy_outlined, size: 18),
              label: Text(context.t('agentSetup')),
            ),
            if (!allowed || here.isNotEmpty)
              TextButton(
                onPressed: () => studio.allowAgents(!allowed),
                child: Text(
                  context.t(allowed ? 'agentDisconnect' : 'agentAllow'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Puts AGENTS.md and CLAUDE.md into the game, never over the person's own.
class GuideButton extends StatefulWidget {
  final Studio studio;
  const GuideButton(this.studio, {super.key});
  @override
  State<GuideButton> createState() => _GuideButtonState();
}

class _GuideButtonState extends State<GuideButton> {
  String? _done;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: _done != null
        ? Text(_done!)
        : OutlinedButton(
            onPressed: () async {
              final studio = widget.studio;
              String text;
              try {
                final made = await studio.agentGuide();
                text = made.isEmpty
                    ? studio.t('agentGuideThere')
                    : studio.t('agentGuideDone', [made.join(', ')]);
              } catch (e) {
                text = '$e';
              }
              if (mounted) setState(() => _done = text);
            },
            child: Text(context.t('agentGuide')),
          ),
  );
}

/// Text to take elsewhere, with a button that copies it.
class CopyBox extends StatefulWidget {
  final Studio studio;
  final String title, text;
  const CopyBox(this.studio, this.title, this.text, {super.key});
  @override
  State<CopyBox> createState() => _CopyBoxState();
}

class _CopyBoxState extends State<CopyBox> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.title, style: context.heading)),
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: widget.text));
                if (mounted) setState(() => _copied = true);
              },
              icon: Icon(_copied ? Icons.check : Icons.copy, size: 16),
              label: Text(widget.studio.t(_copied ? 'copied' : 'copy')),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.c.raised,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(widget.text, style: context.mono),
        ),
      ],
    ),
  );
}
