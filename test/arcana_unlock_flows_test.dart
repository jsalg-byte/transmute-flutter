import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:transmute_flutter/core/data/mock_repositories.dart';
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/providers.dart';
import 'package:transmute_flutter/features/dashboard/presentation/dashboard_screen.dart';
import 'package:transmute_flutter/features/planning/presentation/planning_screen.dart';

void main() {
  testWidgets('Today allows logging a daily recovery check-in', (tester) async {
    final store = MockStore();
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
        GoRoute(path: '/dashboard', builder: (_, _) => const DashboardScreen()),
        GoRoute(path: '/plans', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/session', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/history', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/nutrition', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/goals', builder: (_, _) => const SizedBox()),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [mockStoreProvider.overrideWithValue(store)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final logButton = find.text('Log check-in');
    await tester.scrollUntilVisible(
      logButton,
      300,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.ensureVisible(logButton);
    await tester.pumpAndSettle();
    await tester.tap(logButton);
    await tester.pumpAndSettle();

    expect(find.text('Daily recovery check-in'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Sleep hours (optional, 0–24)'),
      '8.0',
    );
    await tester.tap(find.text('Save check-in'));
    await tester.pumpAndSettle();

    expect(store.recoveryCheckins, hasLength(1));
    expect(store.recoveryCheckins.single.recoveryScore, 4);
    expect(store.recoveryCheckins.single.sleepHours, 8.0);
    expect(find.text('Update check-in'), findsOneWidget);
    expect(find.textContaining('8.0h sleep'), findsOneWidget);
  });

  testWidgets(
    'Planning archives a block with endedReason and links a replacement block',
    (tester) async {
      final store = MockStore();
      store.blocks.add(
        TrainingBlock(
          id: 'block-old',
          name: 'Winter Base',
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2026, 2, 1),
          targetSessionsPerWeek: 3,
          status: TrainingBlockStatus.active,
        ),
      );
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const PlanningScreen()),
          GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/plans', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/history', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/nutrition', builder: (_, _) => const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [mockStoreProvider.overrideWithValue(store)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Archive existing block with an ended reason.
      await tester.tap(find.text('active'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('archived'));
      await tester.pumpAndSettle();

      expect(find.text('Archive training block'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Reason for closing'),
        'Switching to hypertrophy cycle',
      );
      await tester.tap(find.text('Archive block'));
      await tester.pumpAndSettle();

      final archived = store.blocks.firstWhere((b) => b.id == 'block-old');
      expect(archived.status, TrainingBlockStatus.archived);
      expect(archived.endedReason, 'Switching to hypertrophy cycle');
      expect(
        find.text('Closed reason: Switching to hypertrophy cycle'),
        findsOneWidget,
      );

      // 2. Create a new block that replaces the archived block.
      await tester.tap(find.text('New block'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Block name'),
        'Spring Hypertrophy',
      );
      final dropdown = find.byType(DropdownButtonFormField<String?>);
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Winter Base (archived)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      final replacement = store.blocks.firstWhere(
        (b) => b.name == 'Spring Hypertrophy',
      );
      expect(replacement.replacementBlockId, 'block-old');
      expect(find.text('Linked replacement: Winter Base'), findsOneWidget);
    },
  );
}
