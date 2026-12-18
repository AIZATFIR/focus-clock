import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'firebase_sync_service.dart';

class SharedFocusGoal {
  const SharedFocusGoal({required this.id, required this.title});

  final String id;
  final String title;
}

/// Read-only, per-account bridge to the pinned goal shared by Fitrah.
class SharedFocusGoalSyncService {
  SharedFocusGoalSyncService({
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    FlutterSecureStorage? storage,
  }) : _auth = auth,
       _firestore = firestore,
       _storage = storage ?? const FlutterSecureStorage();

  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final FlutterSecureStorage _storage;

  Future<bool> hasConsent(String uid) async =>
      await _storage.read(key: _consentKey(uid)) == 'allowed';

  Future<void> setConsent(String uid, bool allowed) async {
    if (allowed) {
      await _storage.write(key: _consentKey(uid), value: 'allowed');
    } else {
      await _storage.delete(key: _consentKey(uid));
      await _storage.delete(key: _cacheKey(uid));
    }
  }

  Future<SharedFocusGoal?> cachedGoal() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return null;
    final encoded = await _storage.read(key: _cacheKey(user.uid));
    if (encoded == null) return null;
    try {
      final value = jsonDecode(encoded);
      if (value is! Map<String, dynamic> ||
          value['id'] is! String ||
          value['title'] is! String ||
          (value['title'] as String).trim().isEmpty) {
        throw const FormatException('Invalid cached goal');
      }
      return SharedFocusGoal(
        id: value['id'] as String,
        title: value['title'] as String,
      );
    } on FormatException {
      await _storage.delete(key: _cacheKey(user.uid));
      return null;
    } on TypeError {
      await _storage.delete(key: _cacheKey(user.uid));
      return null;
    }
  }

  Future<SharedFocusGoal?> pullPinnedGoal() async {
    final user = _registeredUser();
    await _ensureConsent(user.uid);
    final grouped = <String, List<_GoalOperation>>{};
    var query = _firestore
        .collection('users')
        .doc(user.uid)
        .collection('sync_v1')
        .where('entityType', isEqualTo: 'goal')
        .orderBy(FieldPath.documentId)
        .limit(200);

    while (true) {
      final page = await query.get();
      await _ensureConsent(user.uid);
      for (final doc in page.docs) {
        final operation = _GoalOperation.decode(doc.data(), doc.id);
        grouped.putIfAbsent(operation.entityKey, () => []).add(operation);
      }
      if (page.docs.length < 200) break;
      query = query.startAfterDocument(page.docs.last);
    }

    final pinned = <SharedFocusGoal>[];
    for (final entry in grouped.entries) {
      final goal = _latestGoal(entry.key, entry.value);
      if (goal?['pinned'] == true && goal?['archived'] == false) {
        pinned.add(
          SharedFocusGoal(id: entry.key, title: goal!['title'] as String),
        );
      }
    }
    if (pinned.length > 1) {
      throw StateError('Ada lebih dari satu tujuan utama. Periksa di Fitrah.');
    }
    await _ensureConsent(user.uid);
    final goal = pinned.isEmpty ? null : pinned.single;
    if (goal == null) {
      await _storage.delete(key: _cacheKey(user.uid));
    } else {
      await _storage.write(
        key: _cacheKey(user.uid),
        value: jsonEncode({'id': goal.id, 'title': goal.title}),
      );
    }
    return goal;
  }

  User _registeredUser() {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) {
      throw StateError(
        'Masuk dengan akun terdaftar untuk membaca tujuan Fitrah.',
      );
    }
    return user;
  }

  Future<void> _ensureConsent(String uid) async {
    if (_auth.currentUser?.uid != uid ||
        _auth.currentUser?.isAnonymous != false) {
      throw StateError('Akun berubah. Pengambilan tujuan dihentikan.');
    }
    if (!await hasConsent(uid)) {
      throw StateError('Izin membaca tujuan Fitrah belum aktif.');
    }
  }

  String _consentKey(String uid) => 'focus_clock.fitrah_goal_consent.v1.$uid';
  String _cacheKey(String uid) => 'focus_clock.fitrah_goal_cache.v1.$uid';
}

class _GoalOperation {
  const _GoalOperation(
    this.entityKey,
    this.baseRevision,
    this.payload,
    this.tombstone,
  );

  final String entityKey;
  final int baseRevision;
  final Map<String, dynamic> payload;
  final bool tombstone;

  factory _GoalOperation.decode(Map<String, dynamic> raw, String documentId) {
    const required = {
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
    if (raw.keys.toSet().difference(required).isNotEmpty ||
        required.difference(raw.keys.toSet()).isNotEmpty ||
        raw['version'] != 1 ||
        raw['operationId'] != documentId ||
        raw['sourceStoreId'] is! String ||
        (raw['sourceStoreId'] as String).trim().isEmpty ||
        (raw['sourceStoreId'] as String).length > 256 ||
        (raw['sourceStoreId'] as String).contains('/') ||
        raw['entityType'] != 'goal' ||
        raw['entityKey'] is! String ||
        (raw['entityKey'] as String).trim().isEmpty ||
        (raw['entityKey'] as String).length > 256 ||
        (raw['entityKey'] as String).contains('/') ||
        raw['baseRevision'] is! int ||
        (raw['baseRevision'] as int) < 0 ||
        raw['payload'] is! Map ||
        raw['tombstone'] is! bool) {
      throw const FormatException('Format tujuan Fitrah tidak dikenal.');
    }
    final updatedRaw = raw['updatedAtUtc'];
    final updated = updatedRaw is Timestamp
        ? updatedRaw.toDate().toUtc().toIso8601String()
        : updatedRaw;
    if (updated is! String || DateTime.tryParse(updated) == null) {
      throw const FormatException('Waktu operasi tujuan tidak valid.');
    }
    final payload = Map<String, dynamic>.from(raw['payload'] as Map);
    final canonicalPayload = _normalize(payload);
    final operation = <String, Object?>{
      'version': 1,
      'operationId': raw['operationId'],
      'sourceStoreId': raw['sourceStoreId'],
      'entityType': 'goal',
      'entityKey': raw['entityKey'],
      'baseRevision': raw['baseRevision'],
      'payload': canonicalPayload,
      'updatedAtUtc': DateTime.parse(updated).toUtc().toIso8601String(),
      'tombstone': raw['tombstone'],
    };
    final hash = sha256.convert(utf8.encode(_canonical(operation))).toString();
    if (raw['payloadHash'] != hash) {
      throw const FormatException('Hash tujuan Fitrah tidak cocok.');
    }
    if (raw['acknowledgedAtUtc'] != null &&
        raw['acknowledgedAtUtc'] is! String &&
        raw['acknowledgedAtUtc'] is! Timestamp) {
      throw const FormatException('Acknowledgement tujuan tidak valid.');
    }
    return _GoalOperation(
      raw['entityKey'] as String,
      raw['baseRevision'] as int,
      payload,
      raw['tombstone'] as bool,
    );
  }
}

Map<String, dynamic>? _latestGoal(String id, List<_GoalOperation> operations) {
  final byBase = <int, Map<String, dynamic>>{};
  int? snapshotBase;
  for (final operation in operations) {
    if (operation.tombstone) {
      throw StateError('Tujuan terhapus belum didukung. Periksa di Fitrah.');
    }
    final p = operation.payload;
    final title = p['title'];
    final why = p['why'];
    final date = p['targetDate'];
    if (p['id'] != id ||
        !_isUuid(id) ||
        p['revision'] != operation.baseRevision + 1 ||
        title is! String ||
        title.trim().isEmpty ||
        title.trim().length > 120 ||
        (why != null && (why is! String || why.length > 500)) ||
        (date != null && !_isLocalDate(date)) ||
        p['pinned'] is! bool ||
        p['archived'] is! bool ||
        (p['pinned'] == true && p['archived'] == true) ||
        (p['_snapshot'] != null && p['_snapshot'] is! bool)) {
      throw const FormatException('Isi tujuan Fitrah tidak valid.');
    }
    final existing = byBase[operation.baseRevision];
    if (existing != null && _goalCanonical(existing) != _goalCanonical(p)) {
      throw StateError('Tujuan berubah di dua perangkat. Periksa di Fitrah.');
    }
    byBase[operation.baseRevision] = p;
    if (p['_snapshot'] == true) {
      if (snapshotBase != null && snapshotBase != operation.baseRevision) {
        throw StateError('Riwayat tujuan bercabang. Periksa di Fitrah.');
      }
      snapshotBase = operation.baseRevision;
    }
  }
  var revision = byBase.containsKey(0) ? 0 : (snapshotBase ?? 0);
  if (revision != 0 && !byBase.containsKey(revision)) {
    throw StateError('Riwayat tujuan belum lengkap. Periksa di Fitrah.');
  }
  Map<String, dynamic>? latest;
  while (byBase.containsKey(revision)) {
    latest = byBase[revision];
    revision++;
  }
  if ((latest == null && byBase.isNotEmpty) ||
      byBase.keys.any((b) => b >= revision)) {
    throw StateError('Riwayat tujuan belum lengkap. Periksa di Fitrah.');
  }
  return latest;
}

String _goalCanonical(Map<String, dynamic> goal) => jsonEncode({
  'id': goal['id'],
  'title': goal['title'],
  'why': goal['why'],
  'targetDate': goal['targetDate'],
  'pinned': goal['pinned'],
  'archived': goal['archived'],
  'revision': goal['revision'],
});

Object? _normalize(Object? value) => jsonDecode(jsonEncode(value));

String _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
  }
  if (value is List) return '[${value.map(_canonical).join(',')}]';
  return jsonEncode(value);
}

bool _isUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value);

bool _isLocalDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return false;
  }
  final date = DateTime.tryParse(value);
  return date != null &&
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}' ==
          value;
}

final sharedFocusGoalSyncServiceProvider = Provider<SharedFocusGoalSyncService>(
  (ref) {
    return SharedFocusGoalSyncService(
      auth: ref.watch(firebaseAuthProvider),
      firestore: ref.watch(firestoreProvider),
    );
  },
);

final sharedFocusGoalProvider = FutureProvider<SharedFocusGoal?>((ref) async {
  if (Firebase.apps.isEmpty) return null;
  final user =
      ref.watch(authStateChangesProvider).valueOrNull ??
      ref.watch(firebaseSyncServiceProvider).currentUser;
  if (user == null || user.isAnonymous) return null;
  final service = ref.watch(sharedFocusGoalSyncServiceProvider);
  final cached = await service.cachedGoal();
  if (!await service.hasConsent(user.uid)) return null;
  try {
    return await service.pullPinnedGoal();
  } catch (_) {
    return cached;
  }
});

class SharedGoalRefreshOnResume extends ConsumerStatefulWidget {
  const SharedGoalRefreshOnResume({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SharedGoalRefreshOnResume> createState() =>
      _SharedGoalRefreshOnResumeState();
}

class _SharedGoalRefreshOnResumeState
    extends ConsumerState<SharedGoalRefreshOnResume>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(sharedFocusGoalProvider);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
