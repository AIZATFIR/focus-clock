import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_clock/models/activity.dart';
import 'package:focus_clock/models/app_settings.dart';
import 'package:focus_clock/core/time_math.dart';
import 'package:focus_clock/providers/providers.dart';
import 'package:focus_clock/services/shared_focus_goal_sync_service.dart';
import 'package:focus_clock/features/focusclock/widgets/now_next_card.dart';

void main() {
  testWidgets('day planner remains one tap away during an active block', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 19, 10);
    final activeBlock = Activity()
      ..title = 'Deep work'
      ..startMinute = 9 * 60
      ..endMinute = 12 * 60
      ..ampmHalf = AmPmHalf.am
      ..date = DateTime(2026, 12, 19)
      ..colorValue = 0xffc7a86b
      ..createdAt = now
      ..updatedAt = now;
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith((ref) => Stream.value(AppSettings())),
        sharedFocusGoalProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: NowNextCard(
              activities: [activeBlock],
              now: now,
              date: DateTime(2026, 12, 19),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Susun hari'), findsOneWidget);
    await tester.tap(find.text('Susun hari'));
    await tester.pump();
    expect(container.read(dayPlannerOpenProvider), isTrue);
  });
}
