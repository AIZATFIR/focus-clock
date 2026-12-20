import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';
import 'package:path_provider/path_provider.dart';

import '../models/activity.dart';
import '../models/app_settings.dart';
import '../models/preset.dart';
import '../models/task.dart';
import '../core/theme.dart';
import '../core/preset_symbols.dart';

class IsarService {
  IsarService._(this.isar);
  IsarService.fallback() : isar = null;
  final Isar? isar;

  static List<CollectionSchema<dynamic>> get schemas => [
    PresetSchema,
    ActivitySchema,
    AppSettingsSchema,
    TaskSchema,
  ];

  static Future<IsarService> open() async {
    if (kIsWeb) {
      try {
        await Isar.initializeIsarCore(download: true);
        final isar = await Isar.open(schemas, directory: '', inspector: false);
        await _seed(isar);
        return IsarService._(isar);
      } catch (e) {
        debugPrint('Isar Web fallback mode activated: $e');
        return IsarService.fallback();
      }
    }

    final dir = await getApplicationDocumentsDirectory();
    final isar = await Isar.open(schemas, directory: dir.path, inspector: true);
    await _seed(isar);
    return IsarService._(isar);
  }

  static Future<void> _seed(Isar isar) async {
    final hasPresets = await isar.presets.count() > 0;
    if (!hasPresets) {
      await isar.writeTxn(() async {
        await isar.presets.putAll([
          Preset()
            ..name = 'Deep Work'
            ..colorValue = pastelBookColors[2]
            ..iconKey = 'computer'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Orang terdekat'
            ..colorValue = pastelBookColors[7]
            ..iconKey = 'family'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Hobi'
            ..colorValue = pastelBookColors[6]
            ..iconKey = 'design'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Istirahat penuh'
            ..colorValue = pastelBookColors[4]
            ..iconKey = 'rest'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Olahraga'
            ..colorValue = pastelBookColors[0]
            ..iconKey = 'exercise'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Kreatif'
            ..colorValue = pastelBookColors[4]
            ..iconKey = 'idea'
            ..createdAt = DateTime.now(),
          Preset()
            ..name = 'Penutup hari'
            ..colorValue = pastelBookColors[1]
            ..iconKey = 'wind_down'
            ..createdAt = DateTime.now(),
        ]);
      });
    }
    final presets = await isar.presets.where().findAll();
    final changed = <Preset>[];
    for (final preset in presets) {
      final normalized = PresetSymbols.normalizeLegacyKey(preset.iconKey);
      if (normalized != preset.iconKey) {
        preset.iconKey = normalized;
        changed.add(preset);
      }
    }
    if (changed.isNotEmpty) {
      await isar.writeTxn(() => isar.presets.putAll(changed));
    }
    final hasSettings = await isar.appSettings.count() > 0;
    if (!hasSettings) {
      await isar.writeTxn(() async {
        await isar.appSettings.put(AppSettings());
      });
    }
  }
}
