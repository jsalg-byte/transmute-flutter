import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transmute_flutter/core/data/opengym_catalog.dart';
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OpenGymCatalog demo matching for key movements', () {
    setUpAll(() async {
      await OpenGymCatalog.loadAll();
    });

    test('matches one-arm row variants to Dumbbell One Arm Bent-over Row', () {
      for (final name in const [
        'One Arm Row',
        'One-Arm Row',
        'One-Arm Dumbbell Row',
        'One Arm Dumbbell Row',
        'Dumbbell One-Arm Rows',
        'Dumbbell One Arm Row',
        'Single Arm Row',
        'Single-Arm Dumbbell Row',
      ]) {
        final match = OpenGymCatalog.findMatchSync(name);
        expect(match, isNotNull, reason: 'Expected match for "$name"');
        expect(
          match!.name,
          'Dumbbell One Arm Bent-over Row',
          reason: 'Unexpected match "${match.name}" for "$name"',
        );
        expect(match.gifUrl, contains('0292-C0MA9bC.gif'));
      }
    });

    test('matches dumbbell curl variants accurately', () {
      for (final name in const [
        'Dumbbell Curl',
        'Dumbbell Curls',
        'Dumbbell Bicep Curl',
        'Dumbbell Biceps Curl',
        'Standing Dumbbell Curl',
      ]) {
        final match = OpenGymCatalog.findMatchSync(name);
        expect(match, isNotNull, reason: 'Expected match for "$name"');
        expect(
          match!.name,
          'Dumbbell Biceps Curl',
          reason: 'Unexpected match "${match.name}" for "$name"',
        );
        expect(match.gifUrl, contains('0294-NbVPDMW.gif'));
      }

      for (final name in const [
        'Alternating Dumbbell Curl',
        'Dumbbell Alternating Bicep Curl',
      ]) {
        final match = OpenGymCatalog.findMatchSync(name);
        expect(match, isNotNull, reason: 'Expected match for "$name"');
        expect(
          match!.name,
          'Dumbbell Alternate Biceps Curl',
          reason: 'Unexpected match "${match.name}" for "$name"',
        );
        expect(match.gifUrl, contains('0285-BU15nH4.gif'));
      }
    });

    test('matches tricep kickback variants to dumbbell kickback demos', () {
      for (final name in const [
        'Tricep Kickback',
        'Triceps Kickback',
        'Tricep Kickbacks',
        'Dumbbell Tricep Kickback',
        'Dumbbell Kickback',
      ]) {
        final match = OpenGymCatalog.findMatchSync(name);
        expect(match, isNotNull, reason: 'Expected match for "$name"');
        expect(
          match!.name,
          'Dumbbell Kickback',
          reason: 'Unexpected match "${match.name}" for "$name"',
        );
        expect(match.gifUrl, contains('0333-W6PxUkg.gif'));
      }

      final oneArm = OpenGymCatalog.findMatchSync('One Arm Tricep Kickback');
      expect(oneArm?.name, 'Dumbbell One Arm Kickback');
      expect(oneArm?.gifUrl, contains('0354-bQy2Eni.gif'));
    });

    test('matches bird dog variants to Calistree Bird Dog video, not Upward Facing Dog', () async {
      for (final name in const [
        'Bird Dog',
        'Bird-Dog',
        'Bird Dogs',
        'Birddog',
        'Alternating Bird Dog',
      ]) {
        final match = OpenGymCatalog.findMatchSync(name);
        expect(match, isNotNull, reason: 'Expected match for "$name"');
        expect(
          match!.name,
          'Bird Dog',
          reason: 'Unexpected match "${match.name}" for "$name"',
        );
        expect(match.demoUrl, contains('e0in-264.mp4'));
        expect(match.demoSourceName, 'Calistree');
      }

      final results = await OpenGymCatalog.search(query: 'bird dog');
      expect(results.any((e) => e.name == 'Bird Dog'), isTrue);
    });
  });

  group('preferredWeightUnitProvider account-switch sync', () {
    test(
      'does not leak demo account weight unit after logging out and registering a new account',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        // Wait for initial restore microtask to settle.
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // 1. Log in as demo user and switch preferred unit to kg.
        await container
            .read(authControllerProvider.notifier)
            .login('demo', 'transmute-demo');
        expect(container.read(preferredWeightUnitProvider), WeightUnit.lb);

        await container
            .read(preferencesRepositoryProvider)
            .setWeightUnit(WeightUnit.kg);
        container
            .read(authControllerProvider.notifier)
            .setWeightUnit(WeightUnit.kg);
        expect(container.read(preferredWeightUnitProvider), WeightUnit.kg);

        // Wait for preferencesProvider to settle at kg.
        final demoPrefs = await container.read(preferencesProvider.future);
        expect(demoPrefs.weightUnit, WeightUnit.kg);
        expect(container.read(preferredWeightUnitProvider), WeightUnit.kg);

        // 2. Log out of demo account and create a fresh account.
        await container.read(authControllerProvider.notifier).logout();
        await container
            .read(authControllerProvider.notifier)
            .register('newlifter', 'strongpass1', displayName: 'New Lifter');

        // Immediately after registration (before preferencesProvider finishes
        // refetching) and after preferences resolve, unit must be fresh lb,
        // never stale demo kg.
        expect(container.read(preferredWeightUnitProvider), WeightUnit.lb);
        final newPrefs = await container.read(preferencesProvider.future);
        expect(newPrefs.weightUnit, WeightUnit.lb);
        expect(container.read(preferredWeightUnitProvider), WeightUnit.lb);
      },
    );
  });
}
