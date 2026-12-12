import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transmute_flutter/core/api/api_repositories.dart';
import 'package:transmute_flutter/core/data/mock_repositories.dart';
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/domain/repositories.dart';
import 'package:transmute_flutter/core/providers.dart';

void main() {
  test('mock Arcana only pins revealed cards', () async {
    final repository = MockArcanaRepository();
    expect((await repository.read()).cards, hasLength(15));
    final initial = await repository.read();
    expect(initial.pins[ArcanaSlot.past], 'fool');

    final pinned = await repository.pin(ArcanaSlot.present, 'fool');
    expect(pinned.pins[ArcanaSlot.present], 'fool');
    expect(
      () => repository.pin(ArcanaSlot.becoming, 'magician'),
      throwsA(isA<AppFailure>()),
    );
  });

  test('Arcana controller retains the canonical pin after a refresh', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await container.read(arcanaProvider.future);
    await container.read(arcanaProvider.notifier).pin(
      ArcanaSlot.present,
      'fool',
    );
    await container.read(arcanaProvider.notifier).refresh();

    expect(
      container.read(arcanaProvider).value!.pins[ArcanaSlot.present],
      'fool',
    );
  });

  test('Arcana controller can rebuild after its repository is refreshed', () async {
    final repository = MockArcanaRepository();
    final container = ProviderContainer(
      overrides: [arcanaRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    await container.read(arcanaProvider.future);
    container.invalidate(arcanaRepositoryProvider);
    await Future<void>.delayed(Duration.zero);

    final data = await container.read(arcanaProvider.future);
    expect(data.cards, hasLength(15));
  });

  test(
    'mapArcanaResponse recovers character-spread and double-encoded stageEvidence',
    () {
      final priorJson = jsonEncode({
        'revealed': {
          'summary': 'First session confirmed.',
          'stats': {'qualifiedSessions': 1},
          'earnedAt': '2026-08-01T12:00:00.000Z',
        },
      });
      final corruptedStageEvidence = <String, Object?>{
        for (var i = 0; i < priorJson.length; i += 1) '$i': priorJson[i],
        'refined': {
          'summary': 'Three qualified sessions confirmed.',
          'stats': {'qualifiedSessions': 3, 'activeWeeks': 1},
          'earnedAt': '2026-08-10T12:00:00.000Z',
        },
      };

      final parsed = mapArcanaResponse({
        'ruleVersion': 1,
        'pins': {'past': 'fool'},
        'cards': [
          {
            'id': 'fool',
            'number': '0',
            'name': 'The Fool',
            'focus': 'Beginning the work.',
            'source': 'original-geometric',
            'stage': 'refined',
            'earnedAt': null,
            'stageEvidence': corruptedStageEvidence,
            'nextMilestone': {
              'stage': 'illuminated',
              'description': 'Complete 10 sessions.',
              'current': 2,
              'target': 4,
            },
          },
          {
            'id': 'chariot',
            'number': 'VII',
            'name': 'The Chariot',
            'focus': 'Creating momentum.',
            'source': 'original-geometric',
            'stage': 'revealed',
            'earnedAt': null,
            'stageEvidence': jsonEncode(
              jsonEncode({
                'revealed': {
                  'summary': 'Consistent week recorded.',
                  'stats': {'consistentWeeks': 1},
                  'earnedAt': '2026-08-12T09:00:00.000Z',
                },
              }),
            ),
            'nextMilestone': null,
          },
        ],
      });

      final fool = parsed.cards.first;
      expect(fool.stage, ArcanaStage.refined);
      expect(
        fool.stageEvidence[ArcanaStage.revealed]?.summary,
        'First session confirmed.',
      );
      expect(
        fool.stageEvidence[ArcanaStage.refined]?.summary,
        'Three qualified sessions confirmed.',
      );
      expect(fool.earnedAt, DateTime.parse('2026-08-10T12:00:00.000Z'));

      final chariot = parsed.cards[1];
      expect(
        chariot.stageEvidence[ArcanaStage.revealed]?.summary,
        'Consistent week recorded.',
      );
      expect(chariot.earnedAt, DateTime.parse('2026-08-12T09:00:00.000Z'));
    },
  );
}
