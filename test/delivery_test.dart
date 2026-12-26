import 'dart:async';
import 'dart:convert';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/updater.dart';

import 'fakes.dart';

/// A widget whose writes can be held back or made to fail.
class _Widget extends FakeDevice {
  int failures = 0;
  Completer<void>? hold;
  final written = <String>[];
  int started = 0;

  @override
  Future<void> upcoming(String json) async {
    started++;
    final wait = hold;
    hold = null;
    if (wait != null) await wait.future;
    if (failures > 0) {
      failures--;
      throw PlatformException(code: 'full');
    }
    written.add(json);
    await super.upcoming(json);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('update offers', () {
    late MemoryStore store;
    late List<String> installed;
    late List<Completer<http.Response>> held;
    late http.Response Function() answer;
    var downloads = 0;
    var launchFails = false;
    var digests = <String>[];
    Completer<void>? download;

    Map<String, Object> asset(String name, {int size = 3, String? digest}) => {
      'name': name,
      'size': size,
      'digest': ?digest,
      'browser_download_url': 'https://github.test/$name',
    };

    http.Response release(String version, [List<Object>? assets]) => json({
      'tag_name': 'v$version',
      'assets': assets ?? [asset('trakrr-$version.apk')],
    });

    setUp(() {
      store = MemoryStore();
      installed = [];
      held = [];
      digests = [];
      downloads = 0;
      launchFails = false;
      download = null;
      answer = () => release('2.0.0');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(Updater.channel, (call) async {
            if (call.method == 'sha256') return digests.removeAt(0);
            if (launchFails) throw PlatformException(code: 'denied');
            installed.add(call.arguments as String);
            return null;
          });
    });

    Updater updater({Abi abi = Abi.androidArm64, bool hold = false}) => Updater(
      client: MockClient((request) async {
        if (request.url.host == 'api.github.com') {
          if (!hold) return answer();
          final response = Completer<http.Response>();
          held.add(response);
          return response.future;
        }
        downloads++;
        await download?.future;
        return http.Response(
          request.url.pathSegments.last.substring(0, 3),
          200,
        );
      }),
      store: store,
      version: '1.0.0',
      abi: abi,
    );

    test('a release taken back, or without an APK, clears the offer', () async {
      final u = updater();
      var changes = 0;
      u.addListener(() => changes++);
      for (final (gone, message) in [
        (() => release('1.0.0'), 'You have the latest version.'),
        (() => release('2.0.0', []), 'Version 2.0.0 has no download'),
        (() => http.Response('', 404), 'No releases yet.'),
      ]) {
        answer = () => release('2.0.0');
        await u.check(manual: true);
        expect(u.available, '2.0.0');
        changes = 0;
        answer = gone;

        expect(await u.check(manual: true), startsWith(message));
        expect(u.available, isNull);
        expect(changes, 1);
      }
    });

    test('a passing failure keeps the offer', () async {
      final u = updater();
      await u.check();
      answer = () => http.Response('', 500);
      expect(await u.check(manual: true), contains('HTTP 500'));
      answer = () => throw http.ClientException('offline');
      expect(await u.check(manual: true), 'Cannot reach GitHub.');
      expect(u.available, '2.0.0');
    });

    test('an older answer arriving late changes nothing', () async {
      final u = updater(hold: true);
      final older = u.check(manual: true), newer = u.check(manual: true);
      await pumpEventQueue();
      held[1].complete(release('1.0.0'));
      await newer;
      held[0].complete(release('2.0.0'));

      expect(await older, 'You have the latest version.');
      expect(u.available, isNull);
    });

    test('a check during an install cannot disturb it', () async {
      download = Completer();
      final u = updater();
      await u.check();
      final installing = u.install();
      answer = () => release('1.0.0');

      await u.check(manual: true);
      expect(u.available, '2.0.0');
      download!.complete();
      await installing;

      expect(installed, ['updates/trakrr-2.0.0.apk']);
      expect(store.files, contains('updates/trakrr-2.0.0.apk'));
      expect(u.available, isNull);
    });

    test('only the named arm64 APK is taken, in any order', () async {
      final assets = [
        asset('app-x86_64.apk'),
        asset('trakrr-1.0.0.apk'),
        asset('trakrr-2.0.0.apk'),
      ];
      for (final order in [assets, assets.reversed.toList()]) {
        answer = () => release('2.0.0', order);
        final u = updater();
        await u.check();
        await u.install();
        expect(installed.removeLast(), 'updates/trakrr-2.0.0.apk');
      }
      for (final abi in [Abi.androidArm, Abi.androidX64, Abi.androidIA32]) {
        final u = updater(abi: abi);
        expect(await u.check(), contains('no download for this phone'));
        expect(u.available, isNull);
      }
    });

    test('a damaged copy of the right size is fetched again', () async {
      answer = () =>
          release('2.0.0', [asset('trakrr-2.0.0.apk', digest: 'sha256:good')]);
      await store.write('updates', 'trakrr-2.0.0.apk', [9, 9, 9]);
      final u = updater();
      await u.check();

      digests = ['bad', 'good'];
      await u.install();
      expect((downloads, installed.length, u.error), (1, 1, null));

      // Damaged on the way too: neither kept nor handed over.
      digests = ['bad', 'bad'];
      await u.install();
      expect((installed.length, u.error != null), (1, true));
      expect(store.files, isEmpty);
    });

    test('a refused install can be tried again without downloading', () async {
      final u = updater();
      await u.check();
      launchFails = true;
      await u.install();
      expect(u.error, isNotNull);

      launchFails = false;
      await u.install();
      expect((downloads, installed.length, u.error), (1, 1, null));
    });
  });

  group('the widget snapshot', () {
    late FakeServers servers;
    late _Widget device;

    setUp(() {
      servers = FakeServers();
      device = _Widget();
      configure();
    });

    Future<void> start(WidgetTester tester) => startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: device,
    );

    Map<String, dynamic> snapshot() =>
        jsonDecode(device.releases) as Map<String, dynamic>;

    List<String> titles() => [
      for (final r in snapshot()['releases'] as List) r['title'] as String,
    ];

    Future<void> moveServers(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      for (final (label, address) in [
        ('Sonarr address', 'other:8989'),
        ('Radarr address', 'other:7878'),
      ]) {
        final field = find.widgetWithText(TextField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, address);
      }
      await tester.pump();
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('one server down leaves the other, marked partial', (
      tester,
    ) async {
      servers.down.add('7878');
      await start(tester);

      expect(snapshot()['partial'], true);
      expect(titles(), ['Some Show']);
    });

    testWidgets('nothing of the previous servers stays', (tester) async {
      await start(tester);
      expect(titles(), isNotEmpty);

      servers.down.add('other');
      await moveServers(tester);

      expect(titles(), isEmpty);
      expect(snapshot()['partial'], true);
    });

    testWidgets('a failed write is made again', (tester) async {
      device.failures = 1;
      await start(tester);
      expect(device.written, isEmpty);

      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();

      expect(titles(), contains('Some Show'));
    });

    testWidgets('a slow old write cannot finish last', (tester) async {
      final slow = device.hold = Completer<void>();
      await start(tester);
      servers.down.add('other');
      await moveServers(tester);
      expect(device.started, 1);

      slow.complete();
      await tester.pumpAndSettle();

      expect(device.written.length, greaterThan(1));
      expect(titles(), isEmpty);
    });

    testWidgets('a busy day does not crowd out the next', (tester) async {
      Map<String, dynamic> episode(int number, String day) => {
        'seasonNumber': 1,
        'episodeNumber': number,
        'airDateUtc': '${day}T12:00:00Z',
        'series': {'id': number, 'title': 'Show $number'},
      };
      servers.episodeCalendar = [
        for (var i = 1; i <= 35; i++) episode(i, '2026-03-10'),
        episode(99, '2026-03-11'),
      ];
      await start(tester);

      expect(titles(), contains('Show 99'));
      expect(titles().length, lessThan(30));
    });
  });
}
