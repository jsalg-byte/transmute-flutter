import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/domain/repositories.dart';
import 'package:transmute_flutter/core/providers.dart';
import 'package:transmute_flutter/features/arcana/presentation/arcana_screen.dart';

class _StageShowcaseArcanaRepo implements ArcanaRepository {
  @override
  Future<ArcanaData> read() async => const ArcanaData(
    ruleVersion: 1,
    pins: {
      ArcanaSlot.past: 'fool',
      ArcanaSlot.present: 'world',
      ArcanaSlot.becoming: null,
    },
    cards: [
      ArcanaCard(
        id: 'magician',
        number: 'I',
        name: 'The Magician',
        focus: 'Using every tool.',
        source: 'original-geometric',
        stage: ArcanaStage.unrevealed,
        stageEvidence: {},
      ),
      ArcanaCard(
        id: 'fool',
        number: '0',
        name: 'The Fool',
        focus: 'Beginning the work.',
        source: 'original-geometric',
        stage: ArcanaStage.revealed,
        stageEvidence: {},
      ),
      ArcanaCard(
        id: 'chariot',
        number: 'VII',
        name: 'The Chariot',
        focus: 'Creating momentum.',
        source: 'original-geometric',
        stage: ArcanaStage.refined,
        stageEvidence: {},
      ),
      ArcanaCard(
        id: 'sun',
        number: 'XIX',
        name: 'The Sun',
        focus: 'Reaching a meaningful goal.',
        source: 'original-geometric',
        stage: ArcanaStage.illuminated,
        stageEvidence: {},
      ),
      ArcanaCard(
        id: 'world',
        number: 'XXI',
        name: 'The World',
        focus: 'Completing the cycle.',
        source: 'original-geometric',
        stage: ArcanaStage.mastered,
        stageEvidence: {},
      ),
    ],
  );

  @override
  Future<ArcanaData> pin(ArcanaSlot slot, String cardId) => read();

  @override
  Future<ArcanaData> reconcile() => read();
}

void main() {
  testWidgets('Arcana exposes evidence and an honest empty stage filter', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ArcanaScreen()),
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/plans', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/session', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/history', builder: (_, _) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Personal Arcana'), findsOneWidget);
    expect(find.text('1 of 15 revealed'), findsOneWidget);
    final cardFinder = find.bySemanticsLabel('0 The Fool, Revealed');
    await tester.scrollUntilVisible(cardFinder, 300);
    expect(cardFinder, findsOneWidget);

    await tester.tap(cardFinder);
    await tester.pumpAndSettle();
    expect(find.text('Evidence'), findsOneWidget);
    expect(
      find.text('A qualified session established the record.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    final refinedFinder = find.widgetWithText(ChoiceChip, 'Refined');
    await tester.scrollUntilVisible(refinedFinder, -300);
    await tester.tap(refinedFinder);
    await tester.pumpAndSettle();
    expect(find.textContaining('No cards have reached this stage yet'), findsOneWidget);
  });

  testWidgets(
    'Arcana frames Oswald Wirth artwork pixelated until mastered',
    (tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ArcanaScreen()),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            arcanaRepositoryProvider.overrideWithValue(
              _StageShowcaseArcanaRepo(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll through the collection and inspect each stage's artwork Image.
      for (final (id, stage, expectedPixelWidth) in const [
        ('magician', ArcanaStage.unrevealed, 7),
        ('fool', ArcanaStage.revealed, 11),
        ('chariot', ArcanaStage.refined, 16),
        ('sun', ArcanaStage.illuminated, 24),
        ('world', ArcanaStage.mastered, null),
      ]) {
        final artFinder = find.byKey(ValueKey('arcana_art_${id}_${stage.name}'));
        await tester.scrollUntilVisible(artFinder, 300);
        final imageWidget = tester.widget<Image>(artFinder.last);
        expect(imageWidget.fit, BoxFit.contain);
        if (expectedPixelWidth == null) {
          expect(imageWidget.image, isA<AssetImage>());
          expect(imageWidget.filterQuality, FilterQuality.high);
        } else {
          expect(imageWidget.image, isA<ResizeImage>());
          final resized = imageWidget.image as ResizeImage;
          expect(resized.width, expectedPixelWidth);
          expect(imageWidget.filterQuality, FilterQuality.none);
        }
      }
    },
  );
}
