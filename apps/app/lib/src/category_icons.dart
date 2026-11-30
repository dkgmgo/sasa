import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

/// The drawing of each name in [categoryIconNames]. Constant icons only,
/// so unused Material icons are still tree-shaken from the build.
const Map<String, IconData> categoryIconData = {
  'book': Icons.menu_book_outlined,
  'science': Icons.science_outlined,
  'edit': Icons.edit_note,
  'newspaper': Icons.newspaper,
  'school': Icons.school_outlined,
  'assignment': Icons.assignment_outlined,
  'code': Icons.code,
  'computer': Icons.computer,
  'lightbulb': Icons.lightbulb_outline,
  'brush': Icons.brush_outlined,
  'music': Icons.music_note_outlined,
  'mic': Icons.mic_none,
  'camera': Icons.photo_camera_outlined,
  'language': Icons.translate,
  'calculate': Icons.calculate_outlined,
  'build': Icons.build_outlined,
  'sport': Icons.fitness_center,
  'run': Icons.directions_run,
  'health': Icons.favorite_outline,
  'spa': Icons.spa_outlined,
  'home': Icons.home_outlined,
  'family': Icons.family_restroom,
  'groups': Icons.groups_outlined,
  'mail': Icons.mail_outline,
  'call': Icons.call_outlined,
  'payments': Icons.payments_outlined,
  'shopping': Icons.shopping_cart_outlined,
  'restaurant': Icons.restaurant,
  'travel': Icons.flight,
  'garden': Icons.yard_outlined,
  'pets': Icons.pets,
  'star': Icons.star_outline,
};

/// Shown for a category without an icon, or with one this version does not
/// know.
const IconData defaultCategoryIcon = Icons.label_outline;

/// Shown for unclassified items.
const IconData unclassifiedIcon = Icons.help_outline;

/// The icon of [category]; [unclassifiedIcon] when null.
IconData categoryIcon(Category? category) => category == null
    ? unclassifiedIcon
    : categoryIconData[category.icon] ?? defaultCategoryIcon;
