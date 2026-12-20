import 'package:flutter/material.dart';

class EnergyCategory {
  const EnergyCategory({
    required this.key,
    required this.label,
    required this.icon,
    required this.color,
  });

  final String key;
  final String label;
  final IconData icon;
  final Color color;

  static const all = <EnergyCategory>[
    EnergyCategory(
      key: 'energy:deep_work',
      label: 'Deep work',
      icon: Icons.center_focus_strong_rounded,
      color: Color(0xFFC7A86B),
    ),
    EnergyCategory(
      key: 'energy:social',
      label: 'Orang terdekat',
      icon: Icons.people_alt_outlined,
      color: Color(0xFF78A49A),
    ),
    EnergyCategory(
      key: 'energy:hobby',
      label: 'Hobi',
      icon: Icons.interests_outlined,
      color: Color(0xFFC18C70),
    ),
    EnergyCategory(
      key: 'energy:rest',
      label: 'Istirahat penuh',
      icon: Icons.nights_stay_outlined,
      color: Color(0xFF899CB5),
    ),
    EnergyCategory(
      key: 'energy:workout',
      label: 'Olahraga',
      icon: Icons.fitness_center_rounded,
      color: Color(0xFF8EA77A),
    ),
    EnergyCategory(
      key: 'energy:creative',
      label: 'Kreatif',
      icon: Icons.draw_outlined,
      color: Color(0xFFAD91B4),
    ),
    EnergyCategory(
      key: 'energy:wind_down',
      label: 'Penutup hari',
      icon: Icons.self_improvement_rounded,
      color: Color(0xFFB08F83),
    ),
  ];

  static EnergyCategory? fromKey(String? key) {
    for (final category in all) {
      if (category.key == key) return category;
    }
    // Keep rendering older plans that stored the retired top-level category.
    if (key == 'energy:habits') {
      return const EnergyCategory(
        key: 'energy:habits',
        label: 'Kebiasaan',
        icon: Icons.repeat_rounded,
        color: Color(0xFF9D9B72),
      );
    }
    return null;
  }

  static EnergyCategory? selectableFromKey(String? key) =>
      all.where((category) => category.key == key).firstOrNull;
}
