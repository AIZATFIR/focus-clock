import 'package:flutter/material.dart';

import 'task_symbols.dart';

abstract final class PresetSymbols {
  static const additional = <TaskSymbol>[
    TaskSymbol('wind_down', Icons.nights_stay_outlined, 'Penutup hari'),
    TaskSymbol('sleep', Icons.bedtime_outlined, 'Tidur'),
  ];

  static List<TaskSymbol> get all => [...TaskSymbols.all, ...additional];

  static TaskSymbol? fromKey(String? key) {
    for (final symbol in all) {
      if (symbol.key == key) return symbol;
    }
    return null;
  }

  static IconData iconFor(String? key) =>
      fromKey(normalizeLegacyKey(key))?.icon ?? Icons.circle_outlined;

  static String? normalizeLegacyKey(String? key) {
    if (key == null || key.isEmpty) return key;
    if (fromKey(key) != null) return key;
    return _legacyKeys[key] ?? key;
  }

  static const _legacyKeys = <String, String>{
    '🎯': 'target',
    '💻': 'computer',
    '📖': 'book',
    '📚': 'book',
    '🏃': 'exercise',
    '🏋️': 'exercise',
    '🎨': 'design',
    '🤝': 'meet',
    '🧘': 'rest',
    '💆': 'wind_down',
    '😴': 'sleep',
    '💡': 'idea',
    '✍️': 'write',
    '🎵': 'design',
    '☕': 'rest',
  };
}
