import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../providers/providers.dart';

class OnboardingScreen extends ConsumerWidget {
  const OnboardingScreen({super.key});

  Future<void> _finish(WidgetRef ref) async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    settings.hasCompletedOnboarding = true;
    await ref.read(settingsRepoProvider).update(settings);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => _finish(ref),
                            child: const Text('Lewati'),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Icon(
                          Icons.schedule_rounded,
                          size: 48,
                          color: AppPalette.accent,
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Tujuanmu terlihat.\nLangkah berikutnya jelas.',
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(
                                color: colors.onSurface,
                                fontWeight: FontWeight.w600,
                                height: 1.12,
                              ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Rencanakan malam atau pagi. Susun harimu sekali, lalu mulai dari Deep Work.',
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                color: colors.onSurfaceVariant,
                                height: 1.45,
                              ),
                        ),
                        const SizedBox(height: 32),
                        _GuideStep(
                          number: '01',
                          title: 'Pilih fokus',
                          detail: 'Pilih kegiatan utama untuk hari ini.',
                        ),
                        const SizedBox(height: 20),
                        _GuideStep(
                          number: '02',
                          title: 'Tulis proyek',
                          detail:
                              'Isi dengan hal yang memang sedang kamu kerjakan.',
                        ),
                        const SizedBox(height: 20),
                        _GuideStep(
                          number: '03',
                          title: 'Jadwalkan tindakan',
                          detail:
                              'Pecah jadi langkah nyata dan tempatkan pada jam.',
                        ),
                        const SizedBox(height: 36),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: () => _finish(ref),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Text('Mulai rencana'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.number,
    required this.title,
    required this.detail,
  });

  final String number;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 38,
          child: Text(
            number,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppPalette.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
