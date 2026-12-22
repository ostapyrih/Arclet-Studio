import 'package:flutter/material.dart';

import 'core.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

/// Plays a sound or song of the game as the console does, and stops it.
class Listen extends StatefulWidget {
  final Studio studio;

  /// What Core gets: the `name`, and a volume, pan or unsaved `entry`.
  final Json what;
  const Listen(this.studio, this.what, {super.key});
  @override
  State<Listen> createState() => _ListenState();
}

class _ListenState extends State<Listen> {
  static int _count = 0;
  final String _key = 'listen ${_count++}';
  String? _error;

  Future<void> _press() async {
    setState(() => _error = null);
    final error = await widget.studio.hear(_key, widget.what);
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.studio,
    builder: (context, _) {
      final playing = widget.studio.hearing == _key;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: _press,
            icon: Icon(
              playing ? Icons.stop_rounded : Icons.volume_up_outlined,
              size: 17,
            ),
            label: Text(context.t(playing ? 'listenStop' : 'listen')),
          ),
          if (_error case final String error)
            Text(error, style: context.small.copyWith(color: context.c.rose)),
        ],
      );
    },
  );
}
