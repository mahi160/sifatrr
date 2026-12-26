import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/screens/details.dart';
import 'package:trakrr/widgets.dart';

import 'fakes.dart';

void main() {
  late FakeServers servers;

  const arr = {
    'sonarrUrl': 'home:8989',
    'sonarrKey': 's-key',
    'radarrUrl': 'home:7878',
    'radarrKey': 'r-key',
  };
  const jellyfin = {
    'jellyfinUrl': 'home:8096',
    'jellyfinToken': 'j-token',
    'jellyfinUserId': 'u1',
    'jellyfinUser': 'sifat',
  };

  void configure(Map<String, String> values) =>
      FlutterSecureStorage.setMockInitialValues({...values});

  setUp(() {
    servers = FakeServers();
    configure(arr);
  });

  Future<void> start(WidgetTester tester) => startApp(
    tester,
    servers: servers,
    store: MemoryStore(),
    queued: MemoryQueueStore(),
    device: FakeDevice(),
  );

  /// 320 × 600 dp, set after [start], which picks a size of its own.
  Future<void> small(
    WidgetTester tester, {
    double text = 1,
    bool keyboard = false,
  }) async {
    tester.view.physicalSize = const Size(960, 1800);
    if (keyboard) {
      tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    }
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.first);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String tab) =>
      tap(tester, find.byTooltip(tab));

  Future<void> type(WidgetTester tester, String term) async {
    await tester.enterText(find.byType(TextField).hitTestable(), term);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  /// Lets a timer run without waiting for a spinner to settle.
  Future<void> wait(WidgetTester tester, int seconds) async {
    await tester.pump(Duration(seconds: seconds));
    await tester.pump(const Duration(seconds: 1));
  }

  Map<String, dynamic> download(int id, String title) => {
    'id': id,
    'movieId': 5,
    'downloadId': '$id',
    'title': '$title.1080p',
    'movie': {'title': title},
    'status': 'downloading',
    'size': 100,
    'sizeleft': 25,
  };

  for (final scale in [1.0, 2.0]) {
    testWidgets('a failed search scrolls over the keyboard at $scale', (
      tester,
    ) async {
      await start(tester);
      await open(tester, 'Search');
      await small(tester, text: scale, keyboard: true);
      servers.down.add('home');
      await type(tester, 'hot');

      expect(find.textContaining('Cannot reach Radarr'), findsOneWidget);
      expect(find.textContaining('Cannot reach Sonarr'), findsOneWidget);
      await tester.ensureVisible(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      final focus = tester.widget<TextField>(find.byType(TextField)).focusNode!;
      expect(focus.hasFocus, isTrue);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      await tap(tester, find.byTooltip('Clear search'));
      expect(find.textContaining('Type a title'), findsOneWidget);
    });

    testWidgets('library filters fit and work at $scale', (tester) async {
      configure({...arr, ...jellyfin});
      await start(tester);
      await open(tester, 'Library');
      await small(tester, text: scale, keyboard: true);

      for (final label in ['Downloaded', 'Missing', 'Unwatched', 'All']) {
        final pill = find.widgetWithText(Pill, label);
        await tap(tester, pill);
        expect(tester.widget<Pill>(pill).selected, isTrue);
      }
      await tester.scrollUntilVisible(
        find.byType(PosterCard),
        50,
        scrollable: find.descendant(
          of: find.byType(PosterGrid),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PosterCard).hitTestable(), findsOneWidget);
      await tap(tester, find.byTooltip('Sort'));
      expect(find.text('By name'), findsOneWidget);
    });
  }

  testWidgets('one server down keeps results and offers a retry', (
    tester,
  ) async {
    await start(tester);
    await open(tester, 'Search');
    servers.down.add('7878');
    await type(tester, 'hot');
    expect(find.text('Hot Show'), findsWidgets);
    expect(find.textContaining('Cannot reach Radarr'), findsOneWidget);

    servers.down.clear();
    await tap(tester, find.text('Try again'));
    expect(find.textContaining('Cannot reach'), findsNothing);
    expect(find.byType(PosterCard), findsNWidgets(2));
  });

  testWidgets('results of an earlier term cannot be tapped or come back', (
    tester,
  ) async {
    await start(tester);
    await open(tester, 'Search');
    await type(tester, 'hot');
    await tester.enterText(find.byType(TextField), 'hotter');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(PosterCard).first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DetailsScreen), findsNothing);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(PosterCard).first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DetailsScreen), findsNothing);

    final old = servers.stallLookup = Completer<void>();
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 600));
    servers.stallLookup = null;
    await type(tester, 'new');
    servers.movieLookup = [
      {'title': 'Stale Film', 'tmdbId': 1},
    ];
    old.complete();
    await tester.pumpAndSettle();
    expect(find.text('Stale Film'), findsNothing);
  });

  testWidgets('falling back to search shows the kind that was tapped', (
    tester,
  ) async {
    configure({...arr, 'tmdbKey': 'abc'});
    servers.showLookup = [];
    await start(tester);
    await open(tester, 'Search');
    await tap(
      tester,
      find.widgetWithIcon(Pill, Icons.movie_outlined).hitTestable(),
    );
    await open(tester, 'Discover');
    await tap(tester, find.bySemanticsLabel(RegExp('Hot Show')));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final shows = find.widgetWithText(Pill, 'Shows').hitTestable();
    expect(tester.widget<Pill>(shows).selected, isTrue);
  });

  testWidgets('long errors scroll on a cold offline start', (tester) async {
    const host = 'a-very-long-host-name-for-a-server.example-tailnet.ts.net';
    configure({...arr, 'sonarrUrl': '$host:8989', 'radarrUrl': '$host:7878'});
    servers.down.add(host);
    await start(tester);
    await small(tester, text: 2);

    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    servers.down.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a message is centred when short and scrolls when long', (
    tester,
  ) async {
    Future<void> show(String text) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: Message(
              text,
              action: FilledButton(onPressed: () {}, child: const Text('Go')),
            ),
          ),
        ),
      ),
    );
    await show('Short.');
    final box = tester.getCenter(find.byType(Message));
    final words = tester.getCenter(find.text('Short.'));
    expect(words.dx, box.dx);
    expect((words.dy - box.dy).abs(), lessThan(60));

    await show('Long error. ' * 80);
    await tester.ensureVisible(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Go').hitTestable(), findsOneWidget);
  });

  testWidgets('a missing service is named, with a way to set it up', (
    tester,
  ) async {
    configure({'radarrUrl': 'home:7878', 'radarrKey': 'r-key'});
    await start(tester);
    await open(tester, 'Discover');
    await tap(tester, find.widgetWithIcon(Pill, Icons.tv).hitTestable());
    expect(find.textContaining('Set up Sonarr'), findsOneWidget);
    await tap(tester, find.text('Open Settings'));
    expect(find.text('Run setup again'), findsOneWidget);
  });

  testWidgets('filters that hide everything can be cleared', (tester) async {
    await start(tester);
    await open(tester, 'Library');
    await type(tester, 'zzz');
    expect(find.text('Nothing matches these filters.'), findsOneWidget);
    await tap(tester, find.text('Clear filters'));
    expect(find.byType(PosterCard), findsOneWidget);
  });

  testWidgets('a list that failed is not reported as nothing to do', (
    tester,
  ) async {
    servers.broken.addAll(['/movie', '/queue']);
    servers.collections = [
      {
        'title': 'Set',
        'tmdbId': 9,
        'movies': [
          {'title': 'Part', 'tmdbId': 91},
        ],
      },
    ];
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.text('Collections'));
    expect(find.textContaining('cannot be checked'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await open(tester, 'Home');
    await tap(tester, find.text('Activity'));
    expect(find.textContaining('could not be checked'), findsOneWidget);
    expect(find.text('Nothing is downloading.'), findsNothing);
  });

  testWidgets('a download that stops updating stays and says so', (
    tester,
  ) async {
    servers.queue = [download(77, 'Owned Film')];
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.byType(PosterCard));
    expect(find.widgetWithText(SectionHeader, 'Downloading'), findsOneWidget);

    servers.broken.add('/queue/details');
    for (var i = 0; i < 2; i++) {
      await wait(tester, 5);
      expect(find.textContaining('75%'), findsOneWidget);
      expect(find.textContaining('not updating'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    }

    servers.broken.clear();
    await wait(tester, 5);
    expect(find.textContaining('not updating'), findsNothing);
    expect(find.widgetWithText(SectionHeader, 'Downloading'), findsOneWidget);
  });

  testWidgets('what was playing stays, marked as old', (tester) async {
    configure({...arr, ...jellyfin});
    await start(tester);
    expect(find.text('On Screen'), findsNothing);
    expect(find.text('Now playing'), findsOneWidget);

    servers.broken.add('/Sessions');
    await wait(tester, 10);
    await wait(tester, 10);
    expect(find.text('Now playing'), findsOneWidget);
    expect(find.textContaining('Not updating'), findsOneWidget);

    servers.broken.clear();
    await wait(tester, 10);
    expect(find.textContaining('Not updating'), findsNothing);
  });

  testWidgets('a second removal cannot be started during the first', (
    tester,
  ) async {
    servers.queue = [download(1, 'First'), download(2, 'Second')];
    await start(tester);
    await tap(tester, find.text('Activity'));
    final stall = servers.stalls['DELETE queue/bulk'] = Completer<void>();
    await tap(tester, find.textContaining('First'));
    await tap(tester, find.widgetWithText(ListTile, 'Remove'));
    await tester.tap(find.text('Remove download'));
    await wait(tester, 1);

    expect(find.text('Removing…'), findsOneWidget);
    await tester.tap(find.textContaining('Second'));
    await wait(tester, 1);
    expect(find.text('Cancels the download'), findsNothing);

    servers.broken.add('/queue/bulk');
    stall.complete();
    await tester.pumpAndSettle();
    expect(find.text('Removing…'), findsNothing);
    await tap(tester, find.textContaining('Second'));
    expect(find.text('Cancels the download'), findsOneWidget);
  });

  testWidgets('a second release cannot be picked while one is sent', (
    tester,
  ) async {
    servers.offers = [
      {'guid': 'a', 'indexerId': 1, 'title': 'Release A'},
      {'guid': 'b', 'indexerId': 1, 'title': 'Release B'},
    ];
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.byType(PosterCard));
    await tap(tester, find.byTooltip('Choose a release'));
    final stall = servers.stalls['POST release'] = Completer<void>();
    await tap(tester, find.text('Release A'));
    await tester.tap(find.widgetWithText(FilledButton, 'Download'));
    await wait(tester, 1);

    expect(find.text('Sending…'), findsOneWidget);
    await tester.tap(find.text('Release B'), warnIfMissed: false);
    await wait(tester, 1);
    expect(find.text('Download this release?'), findsNothing);
    stall.complete();
    await tester.pumpAndSettle();
    expect(servers.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  testWidgets('a long synopsis says it can be opened', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    await open(tester, 'Search');
    await type(tester, 'hot');
    await tap(tester, find.bySemanticsLabel(RegExp('Hot Show')));

    await tap(tester, find.text('More'));
    expect(find.text('Less'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a short synopsis offers nothing, a poster is read once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    servers.movies.first['overview'] = 'Short.';
    await start(tester);
    await open(tester, 'Library');
    final label = tester
        .getSemantics(find.bySemanticsLabel(RegExp('Owned Film')).first)
        .label;
    expect('Owned Film'.allMatches(label), hasLength(1));
    expect(label, contains('Downloaded'));

    await tap(tester, find.byType(PosterCard));
    expect(find.text('Short.'), findsOneWidget);
    expect(find.text('More'), findsNothing);
    semantics.dispose();
  });

  testWidgets('an episode without a summary takes no tap', (tester) async {
    servers.shows.add({
      'id': 1,
      'tvdbId': 42,
      'title': 'My Show',
      'statistics': {'episodeFileCount': 0, 'episodeCount': 1},
      'seasons': [
        {'seasonNumber': 1, 'monitored': true},
      ],
    });
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.bySemanticsLabel(RegExp('My Show')));
    await tap(tester, find.text('Season 1'));
    final row = find.widgetWithText(ListTile, '1. First One');
    expect(tester.widget<ListTile>(row).onTap, isNull);
  });

  group('Quick Connect', () {
    Finder button() => find.text('Sign in with Quick Connect');
    Future<void> ask(WidgetTester tester) async {
      await start(tester);
      await open(tester, 'Settings');
      await tester.enterText(
        find.widgetWithText(TextField, 'Jellyfin address'),
        'home:8096',
      );
      await tester.ensureVisible(button());
      await tester.pumpAndSettle();
      await tester.tap(button());
      await wait(tester, 0);
      expect(find.text('123456'), findsOneWidget);
    }

    testWidgets('stops waiting and can start again', (tester) async {
      await ask(tester);
      servers.down.add('8096');
      await wait(tester, 3);
      expect(find.textContaining('Still trying'), findsOneWidget);

      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('not approved in time'), findsOneWidget);
      servers.down.clear();
      await tester.ensureVisible(button());
      await tester.tap(button());
      await wait(tester, 0);
      expect(find.text('123456'), findsOneWidget);

      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('cancelling during an answer signs in nobody', (tester) async {
      await ask(tester);
      final answer = servers.stallApproval = Completer<void>();
      await wait(tester, 3);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      servers.approved = true;
      answer.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Signed in as'), findsNothing);
      expect(button(), findsOneWidget);
      expect(
        servers.requests.where((r) => r.url.path.contains('Authenticate')),
        isEmpty,
      );
    });

    testWidgets('an expired code ends the wait', (tester) async {
      await ask(tester);
      servers.broken.add('/QuickConnect/Connect');
      await wait(tester, 3);
      await tester.pumpAndSettle();
      expect(find.text('123456'), findsNothing);
      expect(find.text('Sign in with Quick Connect'), findsOneWidget);
    });
  });

  testWidgets('a key without an address is not shown as set up', (
    tester,
  ) async {
    configure({
      'sonarrKey': 's-key',
      'radarrAltUrl': 'home:7878',
      'radarrKey': 'r-key',
    });
    await start(tester);
    await open(tester, 'Settings');
    expect(find.bySemanticsLabel('Set up'), findsOneWidget);
  });

  testWidgets('skipping everything says what is still needed', (tester) async {
    configure({});
    await start(tester);
    await tap(tester, find.text('Get started'));
    for (var i = 0; i < 4; i++) {
      await tap(tester, find.text('Skip'));
    }
    expect(find.text('Connect Sonarr or Radarr to start.'), findsOneWidget);
    final done = find.widgetWithText(FilledButton, 'Open Trakrr');
    expect(tester.widget<FilledButton>(done).onPressed, isNull);
  });

  testWidgets('setup says what it needs and which field is missing', (
    tester,
  ) async {
    configure({});
    await start(tester);
    expect(find.textContaining('you need Sonarr or Radarr'), findsOneWidget);
    await tap(tester, find.text('Get started'));
    await tap(tester, find.text('Connect'));
    expect(find.text('Enter the Sonarr address.'), findsOneWidget);
  });
}
