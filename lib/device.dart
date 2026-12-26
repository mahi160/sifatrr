import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'data.dart';
import 'diagnostics.dart';
import 'queue.dart';
import 'settings.dart';
import 'store.dart';

/// What the app asks of the phone beyond drawing screens.
abstract class Device {
  /// Keeps checking in the background while titles wait to be added.
  Future<void> watchQueue(bool waiting);

  Future<void> askToNotify();

  /// Releases for the home screen widget, as JSON.
  Future<void> upcoming(String json);
}

/// An address left behind by a change of network fails soon, not in 30 seconds.
IOClient newClient() =>
    IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 8));

Future<FileQueueStore> queueStore() async => FileQueueStore(
  Directory('${(await getApplicationSupportDirectory()).path}/queue'),
);

const _job = 'queue';

class AndroidDevice implements Device {
  static const _widget = MethodChannel('trakrr/widget');

  @override
  Future<void> watchQueue(bool waiting) async {
    await Workmanager().initialize(backgroundQueue);
    if (!waiting) return Workmanager().cancelByUniqueName(_job);
    await Workmanager().registerPeriodicTask(
      _job,
      _job,
      // Android's shortest.
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  @override
  Future<void> askToNotify() async {
    await FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
  }

  @override
  Future<void> upcoming(String json) async {
    // Read by UpcomingWidget.kt.
    final folder = await getApplicationSupportDirectory();
    // Renamed into place: the widget must never read half a list.
    final part = File('${folder.path}/upcoming.json.part');
    await part.writeAsString(json, flush: true);
    await part.rename('${folder.path}/upcoming.json');
    await _widget.invokeMethod<void>('refresh');
  }
}

/// Runs without the app: sends the queue and says what happened.
@pragma('vm:entry-point')
void backgroundQueue() => Workmanager().executeTask((_, _) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final queue = AddQueue(await queueStore());
  await runQueueJob(
    queue,
    send: () async {
      final client = newClient();
      try {
        return await queue.send(
          Services(
            await Settings.load(),
            client,
            store: FileStore(await getApplicationCacheDirectory()),
            queue: queue,
          ),
        );
      } finally {
        client.close();
      }
    },
    notify: _notify,
    watch: (waiting) => waiting
        ? AndroidDevice().watchQueue(true)
        : Workmanager().cancelByUniqueName(_job),
  );
  return true;
});

/// One run of the background task, ending the job when nothing is left.
Future<void> runQueueJob(
  AddQueue queue, {
  required Future<List<Sent>> Function() send,
  required Future<void> Function(List<Sent> sent) notify,
  required Future<void> Function(bool waiting) watch,
}) async {
  await queue.load();
  if (queue.pending) {
    final sent = await send();
    try {
      await notify(sent);
    } catch (e) {
      // Added all the same.
      diagnose('notification', e);
    }
    await queue.load();
  }
  if (queue.pending || queue.failure != null) return;
  await watch(false);
  // The app may have queued a title meanwhile.
  await queue.load();
  if (queue.pending) await watch(true);
}

Future<void> _notify(List<Sent> sent) async {
  if (sent.isEmpty) return;
  final notifications = FlutterLocalNotificationsPlugin();
  await notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat'),
    ),
  );
  for (final (:title, :error) in sent) {
    await notifications.show(
      id: title.name.hashCode,
      title: error == null
          ? 'Added ${title.title}'
          : 'Could not add ${title.title}',
      body: error,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('queue', 'Added titles'),
      ),
    );
  }
}
