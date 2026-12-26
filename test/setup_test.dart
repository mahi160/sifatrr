import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/api.dart';
import 'package:trakrr/screens/details.dart';
import 'package:trakrr/settings.dart';

import 'fakes.dart';

/// Secure storage that can be made to fail.
class BrokenStorage extends TestFlutterSecureStoragePlatform {
  BrokenStorage(super.data);

  bool failWrite = false;

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (failWrite) throw Exception('No space left');
    data[key] = value;
  }
}

void main() {
  late FakeServers servers;
  late MemoryQueueStore queued;
  MockStreamHandlerEventSink? network;

  const arr = {
    'sonarrUrl': 'home:8989',
    'sonarrKey': 's-key',
    'radarrUrl': 'home:7878',
    'radarrKey': 'r-key',
    'deviceId': 'trakrr-old',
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
    queued = MemoryQueueStore();
    configure(arr);
  });

  Future<void> start(WidgetTester tester) => startApp(
    tester,
    servers: servers,
    store: MemoryStore(),
    queued: queued,
    device: FakeDevice(),
    network: (events) => network = events,
  );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.first);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String tab) =>
      tap(tester, find.byTooltip(tab));

  /// For while a spinner keeps the screen from settling.
  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> enter(WidgetTester tester, String label, String value) async {
    final field = find.widgetWithText(TextField, label);
    await tester.ensureVisible(field);
    await tester.enterText(field, value);
    await tester.pump();
  }

  testWidgets('a title found while away is looked up before adding (B06)', (
    tester,
  ) async {
    configure({...arr, 'tmdbKey': 'abc'});
    servers
      ..down.add('home')
      ..movieLookup = [
        {'title': 'Far Film', 'tmdbId': 61, 'titleSlug': 'far-film-61'},
      ];
    await start(tester);
    await open(tester, 'Search');
    await tester.enterText(find.byType(TextField), 'far');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Far Film'));

    servers.down.clear();
    network!.success(null);
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(FilledButton, 'Add'));
    await tap(tester, find.text('Add to Radarr'));

    final body = jsonDecode(servers.post.body) as Map;
    expect(body['titleSlug'], 'far-film-61');
    expect(body['tmdbId'], 61);
    expect(body['qualityProfileId'], 4);
    expect(body['rootFolderPath'], '/tv/Cartoon');
  });

  test('settings are saved whole, and 0.3.0 ones are kept (B09)', () async {
    final storage = BrokenStorage({...arr});
    FlutterSecureStoragePlatform.instance = storage;
    final old = await Settings.load();
    expect(old['sonarrKey'], 's-key');
    expect(old['deviceId'], 'trakrr-old');

    Settings changed(String host) =>
        Settings({...old.values, 'sonarrUrl': host, 'sonarrKey': '$host-key'});
    storage.failWrite = true;
    await expectLater(changed('lost').save(), throwsException);
    var now = await Settings.load();
    expect((now['sonarrUrl'], now['sonarrKey']), ('home:8989', 's-key'));

    storage.failWrite = false;
    await Future.wait([changed('one').save(), changed('two').save()]);
    now = await Settings.load();
    expect((now['sonarrUrl'], now['sonarrKey']), ('two', 'two-key'));
    expect(now['deviceId'], 'trakrr-old');
    // What 0.3.0 wrote is left as it was.
    expect(storage.data['sonarrKey'], 's-key');
  });

  testWidgets('unreadable settings are retried, not forgotten (B10)', (
    tester,
  ) async {
    configure({'settings': 'damaged'});
    await start(tester);
    expect(find.textContaining('could not be read'), findsOneWidget);
    expect(find.text('Welcome to Trakrr'), findsNothing);

    await const FlutterSecureStorage().write(
      key: 'settings',
      value: jsonEncode({'version': 1, 'values': arr}),
    );
    await tap(tester, find.text('Try again'));
    expect(find.text('Owned Film'), findsOneWidget);
  });

  testWidgets('starting over keeps one device id (B10)', (tester) async {
    configure({'settings': 'damaged'});
    await start(tester);
    await tap(tester, find.text('Start over'));
    await tap(tester, find.text('Erase'));
    expect(find.text('Welcome to Trakrr'), findsOneWidget);

    final id = (await Settings.load())['deviceId'];
    expect(id, startsWith('trakrr-'));
    await start(tester);
    expect((await Settings.load())['deviceId'], id);
  });

  testWidgets('a sign-in does not follow to another server (B11)', (
    tester,
  ) async {
    configure({...arr, ...jellyfin});
    servers.jellyfinIds['other'] = 'second';
    await start(tester);
    await open(tester, 'Settings');
    servers.requests.clear();

    // The same server by another name keeps the sign-in.
    await enter(tester, 'Jellyfin Tailscale address (optional)', 'tail:8096');
    await tap(tester, find.text('Save'));
    expect((await Settings.load())['jellyfinToken'], 'j-token');

    await open(tester, 'Settings');
    await enter(tester, 'Jellyfin address', 'other:8096');
    await tap(tester, find.text('Save'));
    final saved = await Settings.load();
    expect(saved['jellyfinUrl'], 'other:8096');
    expect(saved['jellyfinToken'], '');
    expect(find.textContaining('Sign in to Jellyfin again'), findsOneWidget);
    for (final request in servers.requests) {
      if (request.url.host != 'other') continue;
      expect(request.headers['Authorization'] ?? '', isNot(contains('Token=')));
    }
  });

  testWidgets('signing out tells the server signed in to (B11)', (
    tester,
  ) async {
    configure({...arr, ...jellyfin});
    await start(tester);
    await open(tester, 'Settings');
    await enter(tester, 'Jellyfin address', 'other:8096');
    await tap(tester, find.text('Sign out'));

    final sent = servers.requests.singleWhere(
      (r) => r.url.path == '/Sessions/Logout',
    );
    expect(sent.url.host, 'home');
  });

  testWidgets('a late sign-in is dropped (B11)', (tester) async {
    await start(tester);
    await open(tester, 'Settings');
    await enter(tester, 'Jellyfin address', 'home:8096');
    await tap(tester, find.text('Use a password instead'));
    Future<Completer<void>> signIn() async {
      final answer = servers.stalls['AuthenticateByName'] = Completer<void>();
      await tester.ensureVisible(find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await frames(tester);
      return answer;
    }

    Future<void> nobody(Completer<void> answer) async {
      answer.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Signed in as'), findsNothing);
      expect((await Settings.load())['jellyfinToken'], '');
    }

    var answer = await signIn();
    await enter(tester, 'Jellyfin address', 'other:8096');
    await nobody(answer);

    answer = await signIn();
    await tester.ensureVisible(find.text('Use Quick Connect instead'));
    await tester.tap(find.text('Use Quick Connect instead'));
    await nobody(answer);

    // One that is wanted keeps what else was being typed meanwhile.
    await tester.ensureVisible(find.text('Use a password instead'));
    await tester.tap(find.text('Use a password instead'));
    await tester.pump();
    answer = await signIn();
    await enter(tester, 'Sonarr address', 'draft:8989');
    answer.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Signed in as'), findsOneWidget);
    expect(find.text('draft:8989'), findsOneWidget);
    expect((await Settings.load())['sonarrUrl'], 'home:8989');
  });

  testWidgets('Back drops a lookup still under way (B12)', (tester) async {
    configure({...arr, 'tmdbKey': 'abc'});
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.text('Owned Film'));
    final similar = find.bySemanticsLabel(RegExp('Hot Film'));
    await tester.scrollUntilVisible(
      similar,
      200,
      scrollable: find
          .descendant(
            of: find.byType(DetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(similar);
    await tester.pumpAndSettle();
    servers.stallLookup = Completer<void>();
    await tester.tap(similar);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    servers.stallLookup!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(DetailsScreen), findsNothing);
  });

  testWidgets('a lookup answered after leaving opens nothing (B12)', (
    tester,
  ) async {
    await start(tester);
    await open(tester, 'Discover');
    servers.stallLookup = Completer<void>();
    await tester.tap(find.text('Hot Film'));
    await tester.pump();
    await tester.tap(find.byTooltip('Home'));
    await tester.pump(const Duration(seconds: 1));
    servers.stallLookup!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(DetailsScreen), findsNothing);
  });

  testWidgets('a check answered after an edit does not advance (B12)', (
    tester,
  ) async {
    configure({});
    await start(tester);
    await tap(tester, find.text('Get started'));
    await enter(tester, 'Sonarr address', 'home:8989');
    await enter(tester, 'Sonarr API key', 's-key');
    final answer = servers.stalls['system/status'] = Completer<void>();
    await tester.tap(find.text('Connect'));
    await frames(tester);
    await enter(tester, 'Sonarr API key', 'another');
    answer.complete();
    await tester.pumpAndSettle();

    expect(find.text('Connect Sonarr'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('setup run again stays open when saving fails (B12)', (
    tester,
  ) async {
    final storage = BrokenStorage({...arr});
    FlutterSecureStoragePlatform.instance = storage;
    await start(tester);
    await open(tester, 'Settings');
    await tap(tester, find.text('Run setup again'));
    await tap(tester, find.text('Get started'));
    for (var i = 0; i < 4; i++) {
      await tap(tester, find.text('Skip'));
    }
    storage.failWrite = true;
    await tap(tester, find.text('Open Trakrr'));

    expect(find.text('You are set'), findsOneWidget);
    expect(find.text('Could not save the settings.'), findsOneWidget);
  });

  test('a probe from an earlier network is not sent to (B13)', () async {
    final posted = <String>[];
    // On the first network only a answers, slowly.
    var slow = true;
    final first = Completer<void>();
    final late = ArrClient(
      name: 'Radarr',
      urls: ['a:7878', 'b:7878'],
      apiKey: 'k',
      client: MockClient((request) async {
        final host = request.url.host;
        if (request.method == 'POST') {
          posted.add(host);
        } else if (slow && host == 'a') {
          await first.future;
        } else if (slow || host == 'a') {
          throw http.ClientException('unreachable');
        }
        return json({'status': 'OK'});
      }),
    );
    final sent = late.post('movie', {});
    await Future<void>.delayed(Duration.zero);
    slow = false;
    late.reconnect();
    first.complete();
    await sent;

    expect(posted, ['b']);
  });

  testWidgets('a slow encrypted address is waited for, not forever (B14)', (
    tester,
  ) async {
    final server = ArrClient(
      name: 'Radarr',
      urls: ['home:7878', '100.64.0.1:7878/radarr'],
      apiKey: 'k',
      client: MockClient((request) async {
        if (request.url.host != 'home') {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        return json({'status': 'OK'});
      }),
    );
    String? chosen;
    unawaited(server.address().then((url) => chosen = url));
    await tester.pump(const Duration(seconds: 1));
    expect(chosen, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(chosen, 'http://home:7878');
    await tester.pump(const Duration(seconds: 2));
  });

  test('which addresses are accepted (B14)', () {
    for (final input in [
      '',
      '192.168.1.10:8989',
      'https://example.com/sonarr/',
      'http://[fd7a:115c:a1e0::1]:8096',
    ]) {
      expect(urlProblem(input), isNull, reason: input);
    }
    for (final input in [
      'ftp://home',
      'http://',
      'http:/home',
      'home:port',
      'home:70000',
      'my server:8989',
      'http://me:secret@home:8989',
      'home:8989?apikey=1',
      'home:8989/#/settings',
    ]) {
      expect(urlProblem(input), isNotNull, reason: input);
    }
  });

  testWidgets('a bad address is named and not saved (B14)', (tester) async {
    await start(tester);
    await open(tester, 'Settings');
    await enter(tester, 'Sonarr address', 'http://me:secret@home:8989');
    expect(find.textContaining('Leave the user name'), findsOneWidget);
    expect(find.text('Plain HTTP: not encrypted'), findsWidgets);
    await tap(tester, find.text('Save'));

    expect((await Settings.load())['sonarrUrl'], 'home:8989');
  });

  testWidgets('history says what its numbers and list cover (D08)', (
    tester,
  ) async {
    configure({...arr, ...jellyfin});
    Map<String, Object> played(String name, [String? at]) => {
      'Id': name,
      'Name': name,
      'Type': 'Movie',
      'RunTimeTicks': 36000000000,
      'UserData': {'Played': true, 'LastPlayedDate': ?at},
    };
    servers.history = [
      for (var i = 0; i < 201; i++) played('Film $i', '2026-03-09T12:00:00Z'),
      played('Old Film', '2025-01-05T12:00:00Z'),
      played('Undated Film'),
    ];
    await start(tester);
    await tap(tester, find.text('History'));

    expect(find.text('201'), findsNWidgets(2)); // Films and hours.
    expect(find.textContaining('A replay is not counted'), findsOneWidget);
    expect(find.textContaining('always the last six months'), findsOneWidget);
    expect(find.textContaining('latest 200 dated items'), findsOneWidget);
    await tap(tester, find.text('All time'));
    expect(find.text('203'), findsNWidgets(2));
    expect(find.textContaining('latest 200 dated items'), findsOneWidget);
  });

  testWidgets('a long title leaves the delete choice usable (D09)', (
    tester,
  ) async {
    servers.movies.first['title'] = 'A Very Long Film Title ' * 8;
    await start(tester);
    await tap(tester, find.textContaining('A Very Long'));
    tester.view.physicalSize = const Size(960, 1800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('More actions'));
    await tap(tester, find.text('Delete'));
    await tap(tester, find.byType(Checkbox));

    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
  });

  testWidgets('many deletions show progress and keep failures (D09)', (
    tester,
  ) async {
    servers.movies
      ..clear()
      ..addAll([
        for (var i = 10; i < 30; i++)
          {'id': i, 'tmdbId': i, 'title': 'Film $i', 'sizeOnDisk': 1 << 30},
      ]);
    servers.undeletable.addAll(['11', '12']);
    await start(tester);
    await open(tester, 'Library');
    await tap(tester, find.text('Free up space'));
    tester.view.physicalSize = const Size(960, 1800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final list = find.byType(Scrollable).last;
    for (var i = 10; i < 30; i++) {
      final box = find.bySemanticsLabel('Select Film $i');
      await tester.scrollUntilVisible(box, 80, scrollable: list);
      await tap(tester, box);
    }
    await tap(tester, find.textContaining('Delete 20'));
    servers.stalls['DELETE '] = Completer<void>();
    await tester.tap(find.text('Delete files'));
    await frames(tester);

    expect(find.text('Deleting 1 of 20…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await frames(tester);
    expect(find.text('Free up space'), findsOneWidget);
    final row = tester.widget<ListTile>(find.byType(ListTile).first);
    expect(row.onTap, isNull);

    servers.stalls['DELETE ']!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Film 11: '), findsOneWidget);
    expect(find.textContaining('Film 12: '), findsOneWidget);
    expect(servers.requests.where((r) => r.method == 'DELETE'), hasLength(20));

    servers.undeletable.clear();
    await tap(tester, find.text('Try again'));
    await tap(tester, find.text('Delete files'));
    expect(servers.movies, isEmpty);
  });
}
