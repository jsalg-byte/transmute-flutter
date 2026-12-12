import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:transmute_flutter/core/data/mock_repositories.dart';
import 'package:transmute_flutter/core/domain/models.dart';
import 'package:transmute_flutter/core/providers.dart';
import 'package:transmute_flutter/features/arcana/presentation/arcana_screen.dart';
import 'package:transmute_flutter/features/social/presentation/friend_invite_screen.dart';
import 'package:transmute_flutter/features/social/presentation/friend_profile_screen.dart';
import 'package:transmute_flutter/features/social/presentation/leaderboards_screen.dart';
import 'package:transmute_flutter/features/social/presentation/social_hub_screen.dart';

void main() {
  testWidgets(
    'FriendProfileScreen displays Partner Arcana Thread and toggles Kudos',
    (tester) async {
      final store = MockStore();
      final router = GoRouter(
        initialLocation: '/friends/profile/friend-alchemist',
        routes: [
          GoRoute(
            path: '/friends/profile/:userId',
            builder: (_, state) => FriendProfileScreen(
              userId: state.pathParameters['userId']!,
            ),
          ),
          GoRoute(
            path: '/friends/sessions/:sessionId',
            builder: (_, _) => const SizedBox(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [mockStoreProvider.overrideWithValue(store)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Arcana thread'), findsOneWidget);
      expect(find.text('0 · The Fool'), findsOneWidget);
      expect(find.text('VII · The Chariot'), findsOneWidget);
      expect(find.text('VIII · Strength'), findsOneWidget);
      expect(find.text('320 XP'), findsOneWidget);

      // Toggle PR Kudos on a recent shared workout.
      final prButton = find.text('PR');
      await tester.scrollUntilVisible(prButton, 250);
      await tester.ensureVisible(prButton.first);
      await tester.pumpAndSettle();
      await tester.tap(prButton.first);
      await tester.pumpAndSettle();

      expect(store.sessionKudos.values.any((s) => s.contains(KudosKind.pr)), isTrue);
    },
  );

  testWidgets(
    'FriendInviteScreen resolves an invite token and sends a friend request',
    (tester) async {
      final store = MockStore();
      final router = GoRouter(
        initialLocation: '/friends/invite/valid-invite-token',
        routes: [
          GoRoute(
            path: '/friends/invite/:token',
            builder: (_, state) =>
                FriendInviteScreen(token: state.pathParameters['token']!),
          ),
          GoRoute(path: '/friends', builder: (_, _) => const SocialHubScreen()),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [mockStoreProvider.overrideWithValue(store)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Alchemist invited you to train on Transmute'),
        findsOneWidget,
      );
      expect(find.text('Send friend request'), findsOneWidget);
    },
  );

  testWidgets(
    'LeaderboardsScreen switches months and toggles between Friends and League',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/friends/leaderboards',
        routes: [
          GoRoute(
            path: '/friends/leaderboards',
            builder: (_, _) => const LeaderboardsScreen(),
          ),
          GoRoute(
            path: '/friends/profile/:userId',
            builder: (_, _) => const SizedBox(),
          ),
          GoRoute(path: '/ranks/leagues', builder: (_, _) => const SizedBox()),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Previous month'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('League'));
      await tester.pumpAndSettle();
      expect(find.text('You are eligible for Leagues'), findsOneWidget);
    },
  );

  testWidgets('ArcanaScreen opens Share Arcana Thread dialog', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ArcanaScreen()),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pumpAndSettle();

    final shareButton = find.text('Share thread');
    expect(shareButton, findsOneWidget);
    await tester.tap(shareButton);
    await tester.pumpAndSettle();

    expect(find.text('Share Arcana Thread'), findsOneWidget);
    expect(find.text('TRANSMUTE · PERSONAL ARCANA'), findsOneWidget);
    expect(find.text('Copy text'), findsOneWidget);
  });

  testWidgets(
    'SocialHubScreen combines friend search with inline add by username',
    (tester) async {
      final store = MockStore();
      final router = GoRouter(
        initialLocation: '/friends',
        routes: [
          GoRoute(path: '/friends', builder: (_, _) => const SocialHubScreen()),
          GoRoute(
            path: '/friends/profile/:userId',
            builder: (_, _) => const SizedBox(),
          ),
          GoRoute(
            path: '/friends/leaderboards',
            builder: (_, _) => const SizedBox(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [mockStoreProvider.overrideWithValue(store)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Separate "Add by Username" button is gone; unified search/add field exists.
      expect(find.text('Add by Username'), findsNothing);
      final field = find.widgetWithText(
        TextField,
        'Search friends or add by @username',
      );
      expect(field, findsOneWidget);

      // Typing a new handle filters friends and surfaces the inline Add card.
      await tester.enterText(field, '@mechanic');
      await tester.pumpAndSettle();

      expect(find.text('Add @mechanic'), findsOneWidget);
      await tester.tap(find.text('Send Request'));
      await tester.pumpAndSettle();

      expect(
        store.outgoingFriends.any((f) => f.username == 'mechanic'),
        isTrue,
      );
    },
  );
}
