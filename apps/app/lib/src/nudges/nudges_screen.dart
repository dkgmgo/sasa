import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import '../data_controller.dart';
import 'nudge_editor.dart';

/// The recurring nudges, each opening its editor.
class NudgesScreen extends StatelessWidget {
  const NudgesScreen({super.key, required this.data});

  final DataController data;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nudges')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: data.config == null
          ? null
          : () => openNudgeEditor(context, data: data),
      icon: const Icon(Icons.add),
      label: const Text('Nudge'),
    ),
    body: ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final config = data.config;
        if (config == null) return const SizedBox.shrink();
        return ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'A nudge reminds you once, when its window starts, unless '
                'enough focus time in its category is already done. Until '
                'then, “I’m free” suggests it.',
              ),
            ),
            if (config.nudges.isEmpty)
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('No nudges'),
                subtitle: Text('Add one for a habit you want to keep.'),
              ),
            for (final n in config.nudges)
              ListTile(
                leading: CategoryIcon(
                  config.categoryById(n.categoryId),
                  size: 24,
                ),
                title: Text(n.title),
                subtitle: Text(describeNudge(n)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openNudgeEditor(context, data: data, editing: n),
              ),
          ],
        );
      },
    ),
  );
}
