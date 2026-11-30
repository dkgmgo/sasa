import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import 'category_icons.dart';
import 'theme/shapes.dart';

/// The icon of a category ([unclassifiedIcon] when null), muted.
class CategoryIcon extends StatelessWidget {
  const CategoryIcon(this.category, {super.key, this.size = 16});

  final Category? category;
  final double size;

  @override
  Widget build(BuildContext context) => Icon(
    categoryIcon(category),
    size: size,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    semanticLabel: category?.name ?? 'Unclassified',
  );
}

/// A small arch in a project's colour.
class ProjectDot extends StatelessWidget {
  const ProjectDot(this.project, {super.key, this.size = 12});

  final Project project;
  final double size;

  @override
  Widget build(BuildContext context) {
    final argb = parseHexColor(project.color);
    final scheme = Theme.of(context).colorScheme;
    return ArchMark(
      color: argb == null ? scheme.outline : Color(argb),
      border: scheme.outlineVariant,
      width: size,
      height: size * 1.2,
    );
  }
}

/// A pill with the category icon and name.
class CategoryTag extends StatelessWidget {
  const CategoryTag(this.category, {super.key});

  final Category? category;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = category == null
        ? scheme.onSurfaceVariant
        : scheme.onSecondaryContainer;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
      decoration: ShapeDecoration(
        color: category == null
            ? scheme.surfaceContainerHigh
            : scheme.secondaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(categoryIcon(category), size: 16, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              category?.name ?? 'Unclassified',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the categories of [config] in a bottom sheet; returns the chosen id.
Future<String?> pickCategory(
  BuildContext context,
  AppConfig config, {
  required String title,
}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(title, style: Theme.of(sheet).textTheme.titleMedium),
        ),
        for (final c in config.categories)
          ListTile(
            leading: CategoryIcon(c, size: 20),
            title: Text(c.name),
            onTap: () => Navigator.of(sheet).pop(c.id),
          ),
      ],
    ),
  ),
);

/// Shows [message] in a snack bar.
void showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
