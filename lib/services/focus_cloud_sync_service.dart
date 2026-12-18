import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/time_math.dart';
import '../data/repositories/activity_repository.dart';
import '../data/repositories/task_repository.dart';
import '../data/storage/fallback_storage.dart';
import '../models/activity.dart';
import '../models/task.dart';
import '../providers/providers.dart';
import 'firebase_sync_service.dart';

const focusCloudScopes = {'activity', 'task'};

class FocusCloudSyncResult {
  const FocusCloudSyncResult({
    required this.uploaded,
    required this.downloaded,
    required this.conflicts,
  });

  final int uploaded;
  final int downloaded;
  final int conflicts;
}

/// Consent-aware Focus Clock adapter for the ecosystem's immutable sync_v1
/// operation format. Chat, settings, and timer state never enter this service.
class FocusCloudSyncService {
  FocusCloudSyncService({
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    required FallbackStorage storage,
    required ActivityRepository activities,
    required TaskRepository tasks,
  }) : _auth = auth,
       _db = firestore,
       _storage = storage,
       _activities = activities,
       _tasks = tasks;

  final FirebaseAuth _auth;
  final FirebaseFirestore _db;
  final FallbackStorage _storage;
  final ActivityRepository _activities;
  final TaskRepository _tasks;
  bool _running = false;

  User _registeredUser() {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) {
      throw StateError('Masuk dengan akun Google untuk sinkronisasi.');
    }
    return user;
  }

  String _consentKey(String uid) => 'focus_clock.sync_consent.v1.$uid';
  String _baselineKey(String uid) => 'focus_clock.sync_baseline.v1.$uid';
  String _pendingKey(String uid) => 'focus_clock.sync_pending.v1.$uid';
  static const _storeIdKey = 'focus_clock.sync_store_id.v1';

  Future<Set<String>> enabledScopes() async {
    final user = _registeredUser();
    final raw = await _storage.read(_consentKey(user.uid));
    if (raw == null) return <String>{};
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return <String>{};
    return focusCloudScopes.where((scope) => decoded[scope] == true).toSet();
  }

  Future<void> setScopeConsent(String scope, bool enabled) async {
    if (!focusCloudScopes.contains(scope)) {
      throw ArgumentError.value(scope, 'scope');
    }
    final user = _registeredUser();
    final raw = await _storage.read(_consentKey(user.uid));
    final current = raw == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    current[scope] = enabled;
    await _storage.write(_consentKey(user.uid), jsonEncode(current));
  }

  Future<FocusCloudSyncResult> syncNow() async {
    if (_running) throw StateError('Sinkronisasi sedang berjalan.');
    final user = _registeredUser();
    final scopes = await enabledScopes();
    if (scopes.isEmpty) {
      throw StateError('Aktifkan sinkronisasi jadwal atau task lebih dulu.');
    }
    _running = true;
    try {
      var uploaded = 0;
      var downloaded = 0;
      var conflicts = 0;
      final baselines = await _readMap(_baselineKey(user.uid));
      final pending = await _readList(_pendingKey(user.uid));
      final remaining = <Map<String, dynamic>>[];

      for (final operation in pending) {
        final type = operation['entityType'] as String? ?? '';
        if (!scopes.contains(type)) {
          remaining.add(operation);
          continue;
        }
        await _push(user.uid, operation);
        await _commitOperation(operation, baselines);
        uploaded++;
      }
      await _writeList(_pendingKey(user.uid), remaining);

      final remote = await _pull(user.uid, scopes);
      final byEntity = <String, List<Map<String, dynamic>>>{};
      for (final operation in remote) {
        final type = operation['entityType'] as String? ?? '';
        final key = operation['entityKey'] as String? ?? '';
        final logicalType = type == 'plannedTask' ? 'task' : type;
        if (!scopes.contains(logicalType)) continue;
        byEntity.putIfAbsent('$logicalType:$key', () => []).add(operation);
      }

      final latest = <String, Map<String, dynamic>>{};
      final brokenChains = <String>{};
      for (final entry in byEntity.entries) {
        final resolved = _latestInChain(entry.value);
        if (resolved == null) {
          brokenChains.add(entry.key);
        } else {
          latest[entry.key] = resolved;
        }
      }

      for (final scope in scopes) {
        if (scope == 'activity') {
          final result = await _syncActivities(
            user.uid,
            latest,
            brokenChains,
            baselines,
          );
          uploaded += result.$1;
          downloaded += result.$2;
          conflicts += result.$3;
        } else {
          final result = await _syncTasks(
            user.uid,
            latest,
            brokenChains,
            baselines,
          );
          uploaded += result.$1;
          downloaded += result.$2;
          conflicts += result.$3;
        }
      }
      await _writeMap(_baselineKey(user.uid), baselines);
      return FocusCloudSyncResult(
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflicts,
      );
    } finally {
      _running = false;
    }
  }

  Future<(int, int, int)> _syncActivities(
    String uid,
    Map<String, Map<String, dynamic>> latest,
    Set<String> brokenChains,
    Map<String, dynamic> baselines,
  ) async {
    var uploaded = 0, downloaded = 0, conflicts = 0;
    final local = await _activities.getAllDirect();
    final byId = {for (final item in local) item.syncId: item};
    final keys = <String>{
      ...byId.keys.map((id) => 'activity:$id'),
      ...baselines.keys.where((key) => key.startsWith('activity:')),
      ...latest.keys.where((key) => key.startsWith('activity:')),
    };
    for (final key in keys) {
      final id = key.substring('activity:'.length);
      final item = byId[id];
      final remote = latest[key];
      final baseline = baselines[key] as Map<String, dynamic>?;
      if (brokenChains.contains(key)) {
        conflicts++;
        continue;
      }
      if (item == null) {
        if (remote == null) continue;
        if (baseline == null) {
          if (remote['tombstone'] == true) continue;
          await _activities.putSynced(
            _activityFromPayload(
              Map<String, dynamic>.from(remote['payload'] as Map),
            ),
          );
          baselines[key] = _baselineFor(remote);
          downloaded++;
        } else if (remote['tombstone'] == true) {
          if (remote['baseRevision'] == baseline['revision']) {
            baselines.remove(key);
          } else {
            conflicts++;
          }
        } else if (_remoteChanged(remote, baseline)) {
          conflicts++;
        } else {
          final operation = await _queueTombstone(
            uid,
            'activity',
            id,
            baseline['revision'] as int,
          );
          await _push(uid, operation);
          await _commitOperation(operation, baselines);
          uploaded++;
        }
        continue;
      }

      final currentHash = _activityContentHash(
        _activityPayload(item, revision: item.syncRevision),
      );
      if (baseline == null) {
        if (remote == null) {
          final op = await _queueOperation(
            uid,
            'activity',
            id,
            0,
            _activityPayload(item, revision: 1),
          );
          await _push(uid, op);
          await _commitOperation(op, baselines);
          uploaded++;
        } else if (remote['tombstone'] == true) {
          conflicts++;
        } else {
          final remotePayload = Map<String, dynamic>.from(
            remote['payload'] as Map,
          );
          if (_activityContentHash(remotePayload) ==
              _activityContentHash(
                _activityPayload(
                  item,
                  revision: remotePayload['revision'] as int? ?? 0,
                ),
              )) {
            item.syncRevision = remotePayload['revision'] as int;
            await _activities.putSynced(item);
            baselines[key] = _baselineFor(remote);
          } else {
            conflicts++;
          }
        }
        continue;
      }

      final localChanged = currentHash != baseline['contentHash'];
      final remoteChanged = remote != null && _remoteChanged(remote, baseline);
      if (localChanged && remoteChanged) {
        conflicts++;
      } else if (remote == null) {
        if (localChanged) {
          final base = baseline['revision'] as int;
          final op = await _queueOperation(
            uid,
            'activity',
            id,
            base,
            _activityPayload(item, revision: base + 1),
          );
          await _push(uid, op);
          await _commitOperation(op, baselines);
          uploaded++;
        }
      } else if (!remoteChanged) {
        if (remote['tombstone'] == true) {
          await _activities.delete(item.id);
          baselines.remove(key);
          downloaded++;
        } else {
          baselines[key] = _baselineFor(remote);
        }
      } else if (remote['tombstone'] == true) {
        await _activities.delete(item.id);
        baselines.remove(key);
        downloaded++;
      } else if (remoteChanged) {
        final remotePayload = Map<String, dynamic>.from(
          remote['payload'] as Map,
        );
        final imported = _activityFromPayload(remotePayload)..id = item.id;
        await _activities.putSynced(imported);
        baselines[key] = _baselineFor(remote);
        downloaded++;
      }
    }
    return (uploaded, downloaded, conflicts);
  }

  Future<(int, int, int)> _syncTasks(
    String uid,
    Map<String, Map<String, dynamic>> latest,
    Set<String> brokenChains,
    Map<String, dynamic> baselines,
  ) async {
    var uploaded = 0, downloaded = 0, conflicts = 0;
    final local = await _tasks.getAll();
    final byId = {for (final item in local) item.syncId: item};
    final activityByLocalId = {
      for (final item in await _activities.getAllDirect()) item.id: item,
    };
    final keys = <String>{
      ...byId.keys.map((id) => 'task:$id'),
      ...baselines.keys.where((key) => key.startsWith('task:')),
      ...latest.keys.where((key) => key.startsWith('task:')),
    };
    for (final key in keys) {
      final id = key.substring('task:'.length);
      final item = byId[id];
      final remote = latest[key];
      final baseline = baselines[key] as Map<String, dynamic>?;
      if (brokenChains.contains(key)) {
        conflicts++;
        continue;
      }
      if (item == null) {
        if (remote == null) continue;
        if (baseline == null) {
          if (remote['tombstone'] == true) continue;
          final imported = _taskFromPayload(
            Map<String, dynamic>.from(remote['payload'] as Map),
            activityByLocalId.values,
          );
          await _tasks.putSynced(imported);
          baselines[key] = _baselineFor(remote);
          downloaded++;
        } else if (remote['tombstone'] == true) {
          if (remote['baseRevision'] == baseline['revision']) {
            baselines.remove(key);
          } else {
            conflicts++;
          }
        } else if (_remoteChanged(remote, baseline)) {
          conflicts++;
        } else {
          final operation = await _queueTombstone(
            uid,
            'task',
            id,
            baseline['revision'] as int,
          );
          await _push(uid, operation);
          await _commitOperation(operation, baselines);
          uploaded++;
        }
        continue;
      }

      final payload = _taskPayload(
        item,
        revision: item.syncRevision,
        activityByLocalId: activityByLocalId,
      );
      final currentHash = _taskContentHash(payload);
      if (baseline == null) {
        if (remote == null) {
          final op = await _queueOperation(
            uid,
            'task',
            id,
            0,
            _taskPayload(
              item,
              revision: 1,
              activityByLocalId: activityByLocalId,
            ),
          );
          await _push(uid, op);
          await _commitOperation(op, baselines);
          uploaded++;
        } else if (remote['tombstone'] == true) {
          conflicts++;
        } else {
          final remotePayload = Map<String, dynamic>.from(
            remote['payload'] as Map,
          );
          if (_taskContentHash(remotePayload) ==
              _taskContentHash(
                _taskPayload(
                  item,
                  revision: remotePayload['revision'] as int,
                  activityByLocalId: activityByLocalId,
                ),
              )) {
            item.syncRevision = remotePayload['revision'] as int;
            await _tasks.putSynced(item);
            baselines[key] = _baselineFor(remote);
          } else {
            conflicts++;
          }
        }
        continue;
      }

      final localChanged = currentHash != baseline['contentHash'];
      final remoteChanged = remote != null && _remoteChanged(remote, baseline);
      if (localChanged && remoteChanged) {
        conflicts++;
      } else if (remote == null) {
        if (localChanged) {
          final base = baseline['revision'] as int;
          final op = await _queueOperation(
            uid,
            'task',
            id,
            base,
            _taskPayload(
              item,
              revision: base + 1,
              activityByLocalId: activityByLocalId,
            ),
          );
          await _push(uid, op);
          await _commitOperation(op, baselines);
          uploaded++;
        }
      } else if (!remoteChanged) {
        if (remote['tombstone'] == true) {
          await _tasks.delete(item.id);
          baselines.remove(key);
          downloaded++;
        } else {
          baselines[key] = _baselineFor(remote);
        }
      } else if (remote['tombstone'] == true) {
        await _tasks.delete(item.id);
        baselines.remove(key);
        downloaded++;
      } else if (remoteChanged) {
        final imported = _taskFromPayload(
          Map<String, dynamic>.from(remote['payload'] as Map),
          activityByLocalId.values,
        )..id = item.id;
        await _tasks.putSynced(imported);
        baselines[key] = _baselineFor(remote);
        downloaded++;
      }
    }
    return (uploaded, downloaded, conflicts);
  }

  bool _remoteChanged(
    Map<String, dynamic> remote,
    Map<String, dynamic> baseline,
  ) {
    final revision = remote['tombstone'] == true
        ? (remote['baseRevision'] as int) + 1
        : ((remote['payload'] as Map)['revision'] as int);
    if (revision != baseline['revision']) return true;
    if (remote['tombstone'] == true) return true;
    final payload = Map<String, dynamic>.from(remote['payload'] as Map);
    return _contentHash(payload) != baseline['contentHash'];
  }

  Future<Map<String, dynamic>> _queueOperation(
    String uid,
    String type,
    String entityKey,
    int baseRevision,
    Map<String, Object?> payload,
  ) async {
    final sourceId = await _storeId();
    final operationId = const Uuid().v4();
    final updatedAt = DateTime.now().toUtc().toIso8601String();
    final core = <String, dynamic>{
      'version': 1,
      'operationId': operationId,
      'sourceStoreId': sourceId,
      'entityType': type,
      'entityKey': entityKey,
      'baseRevision': baseRevision,
      'payload': payload,
      'updatedAtUtc': updatedAt,
      'tombstone': false,
    };
    final operation = <String, dynamic>{
      ...core,
      'payloadHash': _operationHash(core),
      'acknowledgedAtUtc': null,
    };
    final pending = await _readList(_pendingKey(uid));
    pending.add(operation);
    await _writeList(_pendingKey(uid), pending);
    return operation;
  }

  Future<Map<String, dynamic>> _queueTombstone(
    String uid,
    String type,
    String entityKey,
    int baseRevision,
  ) async {
    final sourceId = await _storeId();
    final operationId = const Uuid().v4();
    final updatedAt = DateTime.now().toUtc().toIso8601String();
    final core = <String, dynamic>{
      'version': 1,
      'operationId': operationId,
      'sourceStoreId': sourceId,
      'entityType': type,
      'entityKey': entityKey,
      'baseRevision': baseRevision,
      'payload': {'id': entityKey},
      'updatedAtUtc': updatedAt,
      'tombstone': true,
    };
    final operation = <String, dynamic>{
      ...core,
      'payloadHash': _operationHash(core),
      'acknowledgedAtUtc': null,
    };
    final pending = await _readList(_pendingKey(uid));
    pending.add(operation);
    await _writeList(_pendingKey(uid), pending);
    return operation;
  }

  Future<String> _storeId() async {
    var id = await _storage.read(_storeIdKey);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await _storage.write(_storeIdKey, id);
    }
    return id;
  }

  Future<void> _push(String uid, Map<String, dynamic> operation) async {
    final currentUser = _auth.currentUser;
    if (currentUser?.uid != uid || currentUser?.isAnonymous != false) {
      throw StateError('Akun berubah; sinkronisasi dihentikan.');
    }
    final logicalType = operation['entityType'] == 'plannedTask'
        ? 'task'
        : operation['entityType'] as String;
    if (!(await enabledScopes()).contains(logicalType)) {
      throw StateError('Persetujuan sinkronisasi sudah dimatikan.');
    }
    final reference = _db
        .collection('users')
        .doc(uid)
        .collection('sync_v1')
        .doc(operation['operationId'] as String);
    await _db.runTransaction((transaction) async {
      if (_auth.currentUser?.uid != uid ||
          _auth.currentUser?.isAnonymous != false ||
          !(await enabledScopes()).contains(logicalType)) {
        throw StateError('Akun berubah; sinkronisasi dihentikan.');
      }
      final existing = await transaction.get(reference);
      if (existing.exists) {
        if (existing.data()?['payloadHash'] != operation['payloadHash']) {
          throw StateError('ID operasi dipakai untuk isi berbeda.');
        }
        return;
      }
      final data = Map<String, dynamic>.from(operation)
        ..['updatedAtUtc'] = Timestamp.fromDate(
          DateTime.parse(operation['updatedAtUtc'] as String).toUtc(),
        );
      transaction.set(reference, data);
    });
  }

  Future<List<Map<String, dynamic>>> _pull(
    String uid,
    Set<String> scopes,
  ) async {
    final types = <String>[
      if (scopes.contains('activity')) 'activity',
      if (scopes.contains('task')) ...['task', 'plannedTask'],
    ];
    final collection = _db.collection('users').doc(uid).collection('sync_v1');
    Query<Map<String, dynamic>> query = collection
        .where('entityType', whereIn: types)
        .orderBy('updatedAtUtc')
        .orderBy(FieldPath.documentId)
        .limit(300);
    final result = <Map<String, dynamic>>[];
    while (true) {
      if (_auth.currentUser?.uid != uid ||
          _auth.currentUser?.isAnonymous != false) {
        throw StateError('Akun berubah; unduhan dihentikan.');
      }
      if (!(await enabledScopes()).containsAll(scopes)) {
        throw StateError(
          'Persetujuan sinkronisasi berubah; unduhan dihentikan.',
        );
      }
      final page = await query.get();
      if (_auth.currentUser?.uid != uid ||
          _auth.currentUser?.isAnonymous != false ||
          !(await enabledScopes()).containsAll(scopes)) {
        throw StateError('Akun atau persetujuan berubah; unduhan dihentikan.');
      }
      for (final document in page.docs) {
        final operation = Map<String, dynamic>.from(document.data());
        if (operation['operationId'] != document.id) {
          throw const FormatException(
            'Operasi sinkron tidak cocok dengan lokasinya.',
          );
        }
        final updatedAt = operation['updatedAtUtc'];
        if (updatedAt is Timestamp) {
          operation['updatedAtUtc'] = updatedAt
              .toDate()
              .toUtc()
              .toIso8601String();
        }
        _verifyOperation(operation);
        result.add(operation);
      }
      if (page.docs.length < 300) break;
      query = collection
          .where('entityType', whereIn: types)
          .orderBy('updatedAtUtc')
          .orderBy(FieldPath.documentId)
          .startAfterDocument(page.docs.last)
          .limit(300);
    }
    return result;
  }

  Map<String, dynamic>? _latestInChain(List<Map<String, dynamic>> operations) {
    final sorted = List<Map<String, dynamic>>.of(operations)
      ..sort((a, b) {
        final base = (a['baseRevision'] as int).compareTo(
          b['baseRevision'] as int,
        );
        if (base != 0) return base;
        return (a['updatedAtUtc'] as String).compareTo(
          b['updatedAtUtc'] as String,
        );
      });
    var revision = 0;
    Map<String, dynamic>? latest;
    var cursor = 0;
    while (cursor < sorted.length) {
      final atRevision = sorted
          .where((operation) => operation['baseRevision'] == revision)
          .toList();
      if (atRevision.isEmpty) break;
      final distinct = <String, Map<String, dynamic>>{};
      for (final operation in atRevision) {
        final signature = operation['tombstone'] == true
            ? 'delete'
            : _contentHash(
                Map<String, dynamic>.from(operation['payload'] as Map),
              );
        distinct.putIfAbsent(signature, () => operation);
      }
      if (distinct.length != 1) return null;
      latest = distinct.values.single;
      if (latest['tombstone'] == true) return latest;
      revision = (latest['payload'] as Map)['revision'] as int;
      cursor++;
      if (revision > 1000000) return null;
    }
    return latest;
  }

  void _verifyOperation(Map<String, dynamic> operation) {
    final required = {
      'version',
      'operationId',
      'sourceStoreId',
      'entityType',
      'entityKey',
      'baseRevision',
      'payload',
      'payloadHash',
      'updatedAtUtc',
      'tombstone',
      'acknowledgedAtUtc',
    };
    if (operation.keys.toSet().length != required.length ||
        !operation.keys.toSet().containsAll(required) ||
        operation['version'] != 1 ||
        operation['payload'] is! Map ||
        operation['tombstone'] is! bool ||
        operation['baseRevision'] is! int ||
        operation['operationId'] is! String ||
        operation['entityKey'] is! String ||
        operation['entityType'] is! String ||
        operation['payloadHash'] != _operationHash(operation)) {
      throw const FormatException('Operasi sinkron tidak valid.');
    }
    final payload = Map<String, dynamic>.from(operation['payload'] as Map);
    if (payload['id'] != operation['entityKey'] ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(operation['entityKey'] as String)) {
      throw const FormatException('Identitas operasi sinkron tidak valid.');
    }
  }

  String _operationHash(Map<String, dynamic> source) {
    final core = <String, dynamic>{
      'version': source['version'],
      'operationId': source['operationId'],
      'sourceStoreId': source['sourceStoreId'],
      'entityType': source['entityType'],
      'entityKey': source['entityKey'],
      'baseRevision': source['baseRevision'],
      'payload': source['payload'],
      'updatedAtUtc': source['updatedAtUtc'],
      'tombstone': source['tombstone'],
    };
    return sha256.convert(utf8.encode(_canonical(core))).toString();
  }

  String _contentHash(Map<String, dynamic> payload) {
    final normalized = Map<String, dynamic>.from(payload)..remove('revision');
    if (normalized.containsKey('subtasks')) {
      for (final field in const [
        'location',
        'category',
        'colorValue',
        'symbolKey',
        'activitySyncId',
        'startMinute',
        'endMinute',
        'date',
        'ampmHalf',
      ]) {
        normalized.putIfAbsent(field, () => null);
      }
    }
    return sha256.convert(utf8.encode(_canonical(normalized))).toString();
  }

  String _activityContentHash(Map<String, Object?> payload) =>
      _contentHash(Map<String, dynamic>.from(payload));

  String _taskContentHash(Map<String, Object?> payload) =>
      _contentHash(Map<String, dynamic>.from(payload));

  String _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
    }
    if (value is List) return '[${value.map(_canonical).join(',')}]';
    return jsonEncode(value);
  }

  Map<String, Object?> _activityPayload(
    Activity item, {
    required int revision,
  }) => {
    'id': item.syncId,
    'title': item.title,
    'date': _date(item.date),
    'startMinute': item.startMinute,
    'endMinute': item.endMinute,
    'ampmHalf': item.ampmHalf == AmPmHalf.am ? 'am' : 'pm',
    'description': item.description,
    'focusGoalLink': item.focusGoalLink,
    'iconKey': item.iconKey,
    'colorValue': item.colorValue,
    'recurrence': item.recurrence,
    'recurrenceEndDate': item.recurrenceEndDate == null
        ? null
        : _date(item.recurrenceEndDate!),
    'groupId': item.groupId,
    'importance': item.importance,
    'deadline': item.deadline == null ? null : _date(item.deadline!),
    'isCompleted': item.isCompleted,
    'actualDurationSeconds': item.actualDurationSeconds,
    'isLocked': item.isLocked,
    'excludedDates': item.excludedDates.map(_date).toList()..sort(),
    'createdAtUtc': item.createdAt.toUtc().toIso8601String(),
    'updatedAtUtc': item.updatedAt.toUtc().toIso8601String(),
    'revision': revision,
  };

  Map<String, Object?> _taskPayload(
    Task item, {
    required int revision,
    required Map<int, Activity> activityByLocalId,
  }) {
    final description = _taskDescription(item.description);
    final parent = item.activitySyncId == null && item.activityId != null
        ? activityByLocalId[item.activityId!]
        : null;
    return {
      'id': item.syncId,
      'title': item.title,
      'description': description.$2,
      'location': description.$1,
      'category': item.category,
      'colorValue': item.colorValue,
      'symbolKey': item.symbolKey,
      'importance': item.importance,
      'deadline': item.deadline == null ? null : _date(item.deadline!),
      'isCompleted': item.isCompleted,
      'activitySyncId': item.activitySyncId ?? parent?.syncId,
      'startMinute': item.startMinute,
      'endMinute': item.endMinute,
      'date': item.date == null ? null : _date(item.date!),
      'ampmHalf': item.ampmHalf == AmPmHalf.am ? 'am' : 'pm',
      'subtasks': item.subtasks.map((entry) {
        try {
          final decoded = jsonDecode(entry);
          if (decoded is Map<String, dynamic>) return decoded;
        } catch (_) {}
        return {'title': entry, 'isCompleted': false};
      }).toList(),
      'createdAtUtc': item.createdAt.toUtc().toIso8601String(),
      'updatedAtUtc': (item.updatedAt ?? item.createdAt)
          .toUtc()
          .toIso8601String(),
      'revision': revision,
    };
  }

  (String?, String) _taskDescription(String? description) {
    final lines = (description ?? '').split('\n');
    final locationIndex = lines.indexWhere(
      (line) => line.startsWith('Tempat: '),
    );
    if (locationIndex < 0) return (null, description ?? '');
    final location = lines
        .removeAt(locationIndex)
        .substring('Tempat: '.length)
        .trim();
    return (location.isEmpty ? null : location, lines.join('\n').trim());
  }

  Activity _activityFromPayload(Map<String, dynamic> payload) => Activity()
    ..syncId = payload['id'] as String
    ..syncRevision = payload['revision'] as int
    ..title = payload['title'] as String
    ..date = DateTime.parse(payload['date'] as String)
    ..startMinute = payload['startMinute'] as int
    ..endMinute = payload['endMinute'] as int
    ..ampmHalf = payload['ampmHalf'] == 'pm' ? AmPmHalf.pm : AmPmHalf.am
    ..description = payload['description'] as String
    ..focusGoalLink = payload['focusGoalLink'] as String? ?? ''
    ..iconKey = payload['iconKey'] as String?
    ..colorValue = (payload['colorValue'] as num).toInt()
    ..recurrence = payload['recurrence'] as String
    ..recurrenceEndDate = payload['recurrenceEndDate'] == null
        ? null
        : DateTime.parse(payload['recurrenceEndDate'] as String)
    ..groupId = payload['groupId'] as String?
    ..importance = (payload['importance'] as num).toInt()
    ..deadline = payload['deadline'] == null
        ? null
        : DateTime.parse(payload['deadline'] as String)
    ..isCompleted = payload['isCompleted'] as bool
    ..actualDurationSeconds = (payload['actualDurationSeconds'] as num).toInt()
    ..isLocked = payload['isLocked'] as bool
    ..excludedDates = (payload['excludedDates'] as List)
        .cast<String>()
        .map(DateTime.parse)
        .toList()
    ..createdAt = DateTime.parse(payload['createdAtUtc'] as String).toLocal()
    ..updatedAt = DateTime.parse(payload['updatedAtUtc'] as String).toLocal();

  Task _taskFromPayload(
    Map<String, dynamic> payload,
    Iterable<Activity> activities,
  ) {
    final activitySyncId = payload['activitySyncId'] as String?;
    final parent = activities
        .where((activity) => activity.syncId == activitySyncId)
        .firstOrNull;
    final location = payload['location'] as String?;
    final note = payload['description'] as String? ?? '';
    final combinedDescription = [
      if (location?.isNotEmpty == true) 'Tempat: $location',
      if (note.isNotEmpty) note,
    ].join('\n');
    return Task()
      ..syncId = payload['id'] as String
      ..syncRevision = payload['revision'] as int
      ..title = payload['title'] as String
      ..description = combinedDescription.isEmpty ? null : combinedDescription
      ..category = payload['category'] as String?
      ..colorValue = (payload['colorValue'] as num?)?.toInt()
      ..symbolKey = payload['symbolKey'] as String?
      ..importance = (payload['importance'] as num).toInt()
      ..deadline = payload['deadline'] == null
          ? null
          : DateTime.parse(payload['deadline'] as String)
      ..isCompleted = payload['isCompleted'] as bool
      ..activitySyncId = activitySyncId
      ..activityId = parent?.id
      ..startMinute = payload['startMinute'] as int?
      ..endMinute = payload['endMinute'] as int?
      ..date = payload['date'] == null
          ? null
          : DateTime.parse(payload['date'] as String)
      ..ampmHalf = payload['ampmHalf'] == 'pm' ? AmPmHalf.pm : AmPmHalf.am
      ..subtasks = (payload['subtasks'] as List)
          .map(
            (entry) => entry is String
                ? entry
                : jsonEncode(Map<String, dynamic>.from(entry as Map)),
          )
          .toList()
      ..createdAt = DateTime.parse(payload['createdAtUtc'] as String).toLocal()
      ..updatedAt = DateTime.parse(payload['updatedAtUtc'] as String).toLocal();
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> _baselineFor(Map<String, dynamic> operation) {
    if (operation['tombstone'] == true) {
      return {
        'revision': (operation['baseRevision'] as int) + 1,
        'contentHash': 'deleted',
      };
    }
    final payload = Map<String, dynamic>.from(operation['payload'] as Map);
    return {
      'revision': payload['revision'],
      'contentHash': _contentHash(payload),
    };
  }

  Future<void> _commitOperation(
    Map<String, dynamic> operation,
    Map<String, dynamic> baselines,
  ) async {
    final type = operation['entityType'] as String;
    final key = operation['entityKey'] as String;
    final logicalType = type == 'plannedTask' ? 'task' : type;
    final baselineKey = '$logicalType:$key';
    if (operation['tombstone'] == true) {
      baselines.remove(baselineKey);
    } else {
      final payload = Map<String, dynamic>.from(operation['payload'] as Map);
      if (logicalType == 'activity') {
        final local = (await _activities.getAllDirect())
            .where((item) => item.syncId == key)
            .firstOrNull;
        if (local != null) {
          local.syncRevision = payload['revision'] as int;
          await _activities.putSynced(local);
        }
      } else {
        final local = (await _tasks.getAll())
            .where((item) => item.syncId == key)
            .firstOrNull;
        if (local != null) {
          local.syncRevision = payload['revision'] as int;
          await _tasks.putSynced(local);
        }
      }
      baselines[baselineKey] = _baselineFor(operation);
    }
    final uid = _registeredUser().uid;
    final pending = await _readList(_pendingKey(uid));
    pending.removeWhere(
      (entry) => entry['operationId'] == operation['operationId'],
    );
    await _writeList(_pendingKey(uid), pending);
    await _writeMap(_baselineKey(uid), baselines);
  }

  Future<Map<String, dynamic>> _readMap(String key) async {
    final raw = await _storage.read(key);
    if (raw == null) return <String, dynamic>{};
    final value = jsonDecode(raw);
    return value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> _readList(String key) async {
    final raw = await _storage.read(key);
    if (raw == null) return <Map<String, dynamic>>[];
    final value = jsonDecode(raw);
    if (value is! List) return <Map<String, dynamic>>[];
    return value.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  Future<void> _writeMap(String key, Map<String, dynamic> value) =>
      _storage.write(key, jsonEncode(value));

  Future<void> _writeList(String key, List<Map<String, dynamic>> value) =>
      _storage.write(key, jsonEncode(value));
}

final focusCloudSyncServiceProvider = Provider<FocusCloudSyncService>((ref) {
  return FocusCloudSyncService(
    auth: ref.watch(firebaseAuthProvider),
    firestore: ref.watch(firestoreProvider),
    storage: ref.watch(fallbackStorageProvider),
    activities: ref.watch(activityRepoProvider),
    tasks: ref.watch(taskRepoProvider),
  );
});
