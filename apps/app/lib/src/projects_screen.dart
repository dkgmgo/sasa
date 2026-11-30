import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import 'category_style.dart';
import 'data_controller.dart';
import 'project_editor.dart';

/// The projects with their days, hold state and deadline.
class ProjectsScreen extends StatelessWidget {
  const ProjectsScreen({super.key, required this.data});

  final DataController data;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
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
              'Give each project days of the week, or put it on hold. On a '
              "project's day, other projects wait unless due within 2 days.",
            ),
          ),
          if (config.projects.isEmpty)
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('No projects yet'),
              subtitle: Text(
                'Add one, then choose it in the rules for its tasks.',
              ),
            ),
          for (final p in config.projects)
            ListTile(
              leading: ProjectDot(p, size: 20),
              title: Text(p.name),
              subtitle: Text(describeProject(p)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openProjectEditor(context, data: data, editing: p),
            ),
        ],
      );
    },
  );
}
