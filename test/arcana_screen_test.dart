import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/domain/repositories.dart';
import 'package:transmute_flutter/core/providers.dart';
import 'package:transmute_flutter/features/arcana/presentation/arcana_pixelator.dart';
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
    await tester.ensureVisible(cardFinder);
    await tester.pumpAndSettle();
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

  test('ArcanaPixelator produces uniform mosaic pixel blocks via package:image', () {
    // Build a deterministic 24x24 gradient source image.
    final source = img.Image(width: 24, height: 24);
    for (var y = 0; y < 24; y += 1) {
      for (var x = 0; x < 24; x += 1) {
        source.setPixelRgb(x, y, x * 10, y * 10, 128);
      }
    }
    final sourceBytes = Uint8List.fromList(img.encodePng(source));

    final coarseBytes = ArcanaPixelator.pixelateBytes(
      sourceBytes,
      blockSize: 8,
      width: 24,
    );
    final fineBytes = ArcanaPixelator.pixelateBytes(
      sourceBytes,
      blockSize: 4,
      width: 24,
    );

    expect(coarseBytes, isNotNull);
    expect(fineBytes, isNotNull);
    expect(coarseBytes, isNot(equals(fineBytes)));

    final decoded = img.decodePng(coarseBytes!)!;
    // All pixels inside the top-left 8x8 block share the exact same color.
    final p0 = decoded.getPixel(0, 0);
    final p1 = decoded.getPixel(7, 7);
    expect(p1.r, p0.r);
    expect(p1.g, p0.g);
    expect(p1.b, p0.b);
    // Adjacent block has a different color.
    final nextBlock = decoded.getPixel(8, 8);
    expect(nextBlock.r, isNot(p0.r));
  });

  testWidgets(
    'Arcana frames Oswald Wirth artwork pixelated until mastered',
    (tester) async {
      ArcanaPixelator.clearCache();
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
      // Let real asset bundle loads + package:image pixelation finish.
      await tester.runAsync(() async {
        for (final (id, stage) in const [
          ('magician', ArcanaStage.unrevealed),
          ('fool', ArcanaStage.revealed),
          ('chariot', ArcanaStage.refined),
          ('sun', ArcanaStage.illuminated),
        ]) {
          final size = ArcanaPixelator.blockSizeForStage(stage)!;
          await ArcanaPixelator.loadPixelated(
            rootBundle,
            'assets/transmute/arcana/$id.jpg',
            blockSize: size,
          );
        }
      });
      await tester.pumpAndSettle();

      // Scroll through the collection and inspect each stage's artwork Image.
      for (final (id, stage, isPixelated) in const [
        ('magician', ArcanaStage.unrevealed, true),
        ('fool', ArcanaStage.revealed, true),
        ('chariot', ArcanaStage.refined, true),
        ('sun', ArcanaStage.illuminated, true),
        ('world', ArcanaStage.mastered, false),
      ]) {
        final artFinder = find.byKey(ValueKey('arcana_art_${id}_${stage.name}'));
        await tester.scrollUntilVisible(artFinder, 300);
        await tester.pumpAndSettle();
        final imageWidget = tester.widget<Image>(artFinder.last);
        expect(imageWidget.fit, BoxFit.fill);
        if (!isPixelated) {
          expect(imageWidget.image, isA<AssetImage>());
          expect(imageWidget.filterQuality, FilterQuality.high);
        } else {
          expect(imageWidget.image, isA<MemoryImage>());
          expect(imageWidget.filterQuality, FilterQuality.none);
        }
      }
    },
  );
}
