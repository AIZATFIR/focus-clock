import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../services/firebase_sync_service.dart';
import '../services/focus_cloud_sync_service.dart';
import '../services/shared_focus_goal_sync_service.dart';

Future<void> showGoogleAccountDialog(BuildContext context, WidgetRef ref) async {
  SystemSound.play(SystemSoundType.click);
  HapticFeedback.mediumImpact();

  return showDialog<void>(
    context: context,
    builder: (ctx) => const _GoogleAccountModal(),
  );
}

class _GoogleAccountModal extends ConsumerStatefulWidget {
  const _GoogleAccountModal();

  @override
  ConsumerState<_GoogleAccountModal> createState() => _GoogleAccountModalState();
}

class _GoogleAccountModalState extends ConsumerState<_GoogleAccountModal> {
  bool _isLoading = false;
  bool _syncActivities = false;
  bool _syncTasks = false;
  bool _shareFitrahGoal = false;
  bool _syncPreferencesLoading = false;
  String? _syncPreferencesUid;
  String? _syncStatus;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final user = ref.read(firebaseSyncServiceProvider).currentUser;
    if (user != null && !user.isAnonymous) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadSyncPreferences(user.uid);
      });
    }
  }

  Future<void> _loadSyncPreferences(String uid) async {
    if (_syncPreferencesLoading || _syncPreferencesUid == uid) return;
    setState(() => _syncPreferencesLoading = true);
    try {
      final enabled = await ref.read(focusCloudSyncServiceProvider).enabledScopes();
      final shareGoal = await ref.read(sharedFocusGoalSyncServiceProvider).hasConsent(uid);
      if (!mounted) return;
      setState(() {
        _syncActivities = enabled.contains('activity');
        _syncTasks = enabled.contains('task');
        _shareFitrahGoal = shareGoal;
        _syncPreferencesUid = uid;
      });
    } catch (error) {
      if (mounted) setState(() => _errorMessage = error.toString());
    } finally {
      if (mounted) setState(() => _syncPreferencesLoading = false);
    }
  }

  Future<void> _setFitrahGoalConsent(bool enabled, String uid) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _syncStatus = null;
    });
    try {
      await ref.read(sharedFocusGoalSyncServiceProvider).setConsent(uid, enabled);
      if (enabled) {
        try {
          await ref.read(sharedFocusGoalSyncServiceProvider).pullPinnedGoal();
        } catch (_) {
          if (mounted) {
            setState(() => _syncStatus = 'Izin aktif. Tujuan belum bisa diambil; coba saat online.');
          }
        }
      }
      ref.invalidate(sharedFocusGoalProvider);
      if (mounted) setState(() => _shareFitrahGoal = enabled);
    } catch (error) {
      if (mounted) setState(() => _errorMessage = error.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshFitrahGoal() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _syncStatus = null;
    });
    try {
      final goal = await ref.read(sharedFocusGoalSyncServiceProvider).pullPinnedGoal();
      if (!mounted) return;
      ref.invalidate(sharedFocusGoalProvider);
      setState(() => _syncStatus = goal == null
          ? 'Belum ada tujuan utama yang dipin di Fitrah.'
          : 'Tujuan Fitrah diperbarui.');
    } catch (error) {
      if (mounted) setState(() => _errorMessage = error.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _setSyncScope(String scope, bool enabled) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _syncStatus = null;
    });
    try {
      await ref.read(focusCloudSyncServiceProvider).setScopeConsent(scope, enabled);
      if (!mounted) return;
      setState(() {
        if (scope == 'activity') _syncActivities = enabled;
        if (scope == 'task') _syncTasks = enabled;
      });
    } catch (error) {
      if (mounted) setState(() => _errorMessage = error.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _syncNow() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _syncStatus = null;
    });
    try {
      final result = await ref.read(focusCloudSyncServiceProvider).syncNow();
      if (!mounted) return;
      setState(() {
        _syncStatus = '${result.uploaded} dikirim · ${result.downloaded} diterima · '
            '${result.conflicts} konflik; data lokal tidak ditimpa';
      });
    } catch (error) {
      if (mounted) setState(() => _errorMessage = error.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.mediumImpact();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final syncService = ref.read(firebaseSyncServiceProvider);
      final cred = await syncService.signInWithGoogle();
      final user = cred?.user ?? syncService.currentUser;

      if (user != null) {
        await _loadSyncPreferences(user.uid);
        final email = user.email ?? '';
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF34A853),
              content: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: Colors.white),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Akun tersambung: $email',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      } else {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    } catch (e) {
      debugPrint('Google Sign In error: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString().replaceAll('Exception:', '').trim();
        });
      }
    }
  }

  Future<void> _handleSignOut() async {
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.lightImpact();
    setState(() => _isLoading = true);

    try {
      await ref.read(firebaseSyncServiceProvider).signOut();

      if (mounted) {
        setState(() => _isLoading = false);
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Akun terputus.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authStateChangesProvider).valueOrNull ?? ref.watch(firebaseSyncServiceProvider).currentUser;
    final signedIn = user != null && (user.email?.isNotEmpty ?? false);
    if (signedIn && _syncPreferencesUid != user.uid && !_syncPreferencesLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadSyncPreferences(user.uid);
      });
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: AppPalette.card,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppPalette.accent.withValues(alpha: 0.4), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 24,
                spreadRadius: 4,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Google Brand Multi-Color Top Accent Bar
              ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                child: Row(
                  children: [
                    Expanded(child: Container(height: 5, color: const Color(0xFF4285F4))), // Blue
                    Expanded(child: Container(height: 5, color: const Color(0xFFEA4335))), // Red
                    Expanded(child: Container(height: 5, color: const Color(0xFFFBBC05))), // Yellow
                    Expanded(child: Container(height: 5, color: const Color(0xFF34A853))), // Green
                  ],
                ),
              ),

              Expanded(
                child: SingleChildScrollView(
                  child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Google Brand Header
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: const Center(
                            child: Text(
                              'G',
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF4285F4),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Sign in with Google',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: AppPalette.text,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Sinkronisasi Focus Clock',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppPalette.textDim,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: AppPalette.textDim),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    if (signedIn) ...[
                      // Signed In Status Card with Real Profile Info
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF34A853).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFF34A853).withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: [
                            if (user.photoURL != null && user.photoURL!.isNotEmpty)
                              CircleAvatar(
                                radius: 22,
                                backgroundImage: NetworkImage(user.photoURL!),
                              )
                            else
                              Container(
                                width: 44,
                                height: 44,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF34A853),
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: Text(
                                    (user.displayName?.isNotEmpty == true)
                                        ? user.displayName![0].toUpperCase()
                                        : (user.email?.isNotEmpty == true ? user.email![0].toUpperCase() : 'U'),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
                                  ),
                                ),
                              ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.check_circle_rounded, color: Color(0xFF34A853), size: 14),
                                      const SizedBox(width: 4),
                                      Text(
                                        user.displayName?.isNotEmpty == true ? user.displayName! : 'Google Account Connected',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF34A853),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    user.email ?? '',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: AppPalette.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Jadwal dan task mengikuti izin sinkronisasi. Tujuan Fitrah dibaca saja.',
                        style: TextStyle(fontSize: 12, color: AppPalette.textDim, height: 1.4),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Jadwal', style: TextStyle(color: AppPalette.text, fontSize: 14)),
                        subtitle: const Text('Blok waktu dan aktivitas', style: TextStyle(color: AppPalette.textDim, fontSize: 11)),
                        value: _syncActivities,
                        onChanged: _isLoading || _syncPreferencesLoading
                            ? null
                            : (value) => _setSyncScope('activity', value),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Tujuan Fitrah', style: TextStyle(color: AppPalette.text, fontSize: 14)),
                        subtitle: const Text('Baca tujuan utama terpin; cache lokal. Tidak mengubah Fitrah.', style: TextStyle(color: AppPalette.textDim, fontSize: 11)),
                        value: _shareFitrahGoal,
                        onChanged: _isLoading || _syncPreferencesLoading
                            ? null
                            : (value) => _setFitrahGoalConsent(value, user.uid),
                      ),
                      if (_shareFitrahGoal)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: _isLoading ? null : _refreshFitrahGoal,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Ambil tujuan'),
                          ),
                        ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Task', style: TextStyle(color: AppPalette.text, fontSize: 14)),
                        subtitle: const Text('Task, kategori, dan warna', style: TextStyle(color: AppPalette.textDim, fontSize: 11)),
                        value: _syncTasks,
                        onChanged: _isLoading || _syncPreferencesLoading
                            ? null
                            : (value) => _setSyncScope('task', value),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(_errorMessage!, style: const TextStyle(color: AppPalette.danger, fontSize: 12)),
                      ],
                      if (_syncStatus != null) ...[
                        const SizedBox(height: 8),
                        Text(_syncStatus!, style: const TextStyle(color: AppPalette.textDim, fontSize: 12)),
                      ],
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _isLoading || (!_syncActivities && !_syncTasks)
                              ? null
                              : _syncNow,
                          icon: _isLoading
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.sync_rounded, size: 18),
                          label: const Text('Sinkronkan sekarang'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppPalette.danger,
                              side: const BorderSide(color: AppPalette.danger),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            ),
                            onPressed: _isLoading ? null : _handleSignOut,
                            icon: const Icon(Icons.logout_rounded, size: 18),
                            label: const Text('Keluar'),
                          ),
                          const Spacer(),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppPalette.accent,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Selesai', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ] else ...[
                      const Text(
                        'Masuk opsional. Pilih jenis data sebelum menyinkronkan perangkat.',
                        style: TextStyle(fontSize: 13, color: AppPalette.text, height: 1.4),
                      ),
                      const SizedBox(height: 16),

                      // OAuth Scopes Authorization List
                      const Text(
                        'AKUN & DATA',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppPalette.textDim,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const _ScopeItem(title: 'Google sign-in untuk akun Focus Clock'),
                      const _ScopeItem(title: 'Data tidak dikirim sebelum kamu memilih'),
                      
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppPalette.danger.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppPalette.danger.withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: const TextStyle(color: AppPalette.danger, fontSize: 11),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),

                      // Official Google Sign-In Button
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4285F4),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 2,
                        ),
                        onPressed: _isLoading ? null : _handleGoogleSignIn,
                        icon: _isLoading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : Container(
                                padding: const EdgeInsets.all(2),
                                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                                child: const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontWeight: FontWeight.w900, fontSize: 13)),
                              ),
                        label: Text(
                          _isLoading ? 'Menghubungkan…' : 'Lanjutkan dengan Google',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                    ],
                  ],
                ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScopeItem extends StatelessWidget {
  const _ScopeItem({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const Icon(Icons.check_circle_outline_rounded, size: 15, color: Color(0xFF34A853)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 11, color: AppPalette.text, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
