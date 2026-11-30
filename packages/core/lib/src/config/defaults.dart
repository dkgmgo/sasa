import '../models/activity_template.dart';
import '../models/category.dart';
import '../models/energy.dart';
import '../models/local_time.dart';

/// Time zone used until the user picks another.
const String defaultTimeZone = 'Europe/Paris';

/// The editable starter categories.
List<Category> defaultCategories() => List.unmodifiable([
  const Category(
    id: 'reading',
    name: 'Reading',
    icon: 'book',
    weeklyTargetMin: 8 * 60,
    defaultEnergy: Energy.medium,
    defaultDurationMin: 45,
  ),
  Category(
    id: 'research',
    name: 'Research',
    icon: 'science',
    weeklyTargetMin: 15 * 60,
    defaultEnergy: Energy.high,
    defaultDurationMin: 90,
    preferredWindow: TimeWindow(const LocalTime(9, 0), const LocalTime(12, 0)),
  ),
  const Category(
    id: 'writing',
    name: 'Writing/Blog',
    icon: 'edit',
    weeklyTargetMin: 2 * 60,
    defaultEnergy: Energy.high,
    defaultDurationMin: 60,
  ),
  const Category(
    id: 'news',
    name: 'News/Veille',
    icon: 'newspaper',
    weeklyTargetMin: 60,
    defaultEnergy: Energy.low,
    defaultDurationMin: 20,
  ),
  const Category(
    id: 'teaching',
    name: 'Teaching',
    icon: 'school',
    // Teaching time is driven by the timetable, not a target.
    weeklyTargetMin: 0,
    defaultEnergy: Energy.medium,
    defaultDurationMin: 60,
  ),
  const Category(
    id: 'admin',
    name: 'Admin',
    icon: 'assignment',
    weeklyTargetMin: 60,
    defaultEnergy: Energy.low,
    defaultDurationMin: 30,
  ),
]);

/// The starter suggestion templates, so there is always something to
/// suggest even with an empty task list.
List<ActivityTemplate> defaultTemplates() => List.unmodifiable(const [
  ActivityTemplate(
    id: 'deep-research',
    title: 'Deep research block',
    categoryId: 'research',
    durationMin: 90,
    minChunkMin: 45,
  ),
  ActivityTemplate(
    id: 'read-paper',
    title: 'Read next paper from queue',
    categoryId: 'reading',
    durationMin: 45,
    minChunkMin: 25,
  ),
  ActivityTemplate(
    id: 'news',
    title: 'News/veille',
    categoryId: 'news',
    durationMin: 20,
    maxPerDay: 1,
  ),
  ActivityTemplate(
    id: 'blog',
    title: 'Write blog',
    categoryId: 'writing',
    durationMin: 60,
    minChunkMin: 30,
  ),
]);
