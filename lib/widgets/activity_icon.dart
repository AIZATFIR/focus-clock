import 'package:flutter/material.dart';
import '../features/planner/energy_category.dart';

/// Keeps legacy activity glyphs styled as Material icons and renders user
/// supplied symbols as glyphs instead of losing them to a generic fallback.
class ActivityIcon extends StatelessWidget {
  const ActivityIcon({super.key, this.iconKey, this.size = 20, this.color});

  final String? iconKey;
  final double size;
  final Color? color;

  static const _icons = <String, IconData>{
    'target': Icons.track_changes_rounded,
    'focus': Icons.adjust_rounded,
    'computer': Icons.laptop_mac_rounded,
    'code': Icons.code_rounded,
    'work': Icons.work_outline_rounded,
    'call': Icons.call_outlined,
    'write': Icons.edit_note_rounded,
    'learn': Icons.school_outlined,
    'build': Icons.build_outlined,
    'meet': Icons.groups_outlined,
    'family': Icons.favorite_border_rounded,
    'prayer': Icons.self_improvement_rounded,
    'money': Icons.account_balance_wallet_outlined,
    'home': Icons.home_outlined,
    'travel': Icons.directions_walk_rounded,
    'email': Icons.mail_outline_rounded,
    'shop': Icons.shopping_bag_outlined,
    'health': Icons.health_and_safety_outlined,
    'food': Icons.restaurant_outlined,
    'design': Icons.draw_outlined,
    'task': Icons.check_circle_outline_rounded,
    'wind_down': Icons.nights_stay_outlined,
    'sleep': Icons.bedtime_outlined,
    'mic': Icons.mic_none_rounded,
    'book': Icons.menu_book_rounded,
    'running': Icons.directions_run_rounded,
    'art': Icons.palette_outlined,
    'music': Icons.music_note_rounded,
    'writing': Icons.edit_note_rounded,
    'thinking': Icons.psychology_alt_rounded,
    'meditate': Icons.self_improvement_rounded,
    'launch': Icons.rocket_launch_rounded,
    'idea': Icons.lightbulb_outline_rounded,
    'bolt': Icons.bolt_rounded,
    'nature': Icons.spa_outlined,
    'nutrition': Icons.restaurant_menu_rounded,
    'exercise': Icons.directions_run_rounded,
    'rest': Icons.self_improvement_rounded,
    'edit': Icons.edit_rounded,
    'coffee': Icons.coffee_rounded,
    '🎯': Icons.adjust_rounded,
    '💻': Icons.laptop_mac_rounded,
    '📖': Icons.menu_book_rounded,
    '🏃': Icons.directions_run_rounded,
    '🎨': Icons.palette_outlined,
    '🎵': Icons.music_note_rounded,
    '✍️': Icons.edit_rounded,
    '🧠': Icons.psychology_alt_rounded,
    '☕': Icons.coffee_rounded,
    '🧘': Icons.self_improvement_rounded,
    '🔥': Icons.local_fire_department_outlined,
    '🚀': Icons.rocket_launch_rounded,
    '💡': Icons.lightbulb_outline_rounded,
    '📌': Icons.push_pin_outlined,
    '⚡': Icons.bolt_rounded,
    '🏋️': Icons.fitness_center_rounded,
    '😇': Icons.sentiment_satisfied_alt_rounded,
    '💪': Icons.fitness_center_rounded,
    '🎬': Icons.movie_outlined,
  };

  static IconData dataFor(String? key) =>
      _icons[key?.trim()] ?? Icons.circle_outlined;

  @override
  Widget build(BuildContext context) {
    final key = iconKey?.trim() ?? '';
    final energyCategory = EnergyCategory.fromKey(key);
    if (energyCategory != null) {
      return Icon(
        energyCategory.icon,
        size: size,
        color: color ?? energyCategory.color,
      );
    }
    return Icon(dataFor(key), size: size, color: color);
  }
}
