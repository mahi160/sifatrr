import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';

/// Where [diagnose] writes; nowhere in a release build.
void Function(String line) diagnosticsSink = kDebugMode
    ? (line) => debugPrint(line)
    : (_) {};

final _seen = <String>{};

/// For tests: what has been said before is said again.
void resetDiagnostics() => _seen.clear();

/// Notes a failure that was otherwise swallowed. Only [operation], a fixed
/// name, and the kind of [error] are written: its text could hold addresses,
/// keys or titles. Each pair once, so polling cannot flood the log.
void diagnose(String operation, Object error) {
  final category = switch (error) {
    NetworkException() => 'network',
    WrongServerException() => 'wrong server',
    ApiException(status: 401 || 403) => 'auth',
    ApiException() => 'server',
    FormatException() || TypeError() => 'parse',
    FileSystemException() => 'storage',
    PlatformException() || MissingPluginException() => 'platform',
    _ => 'other',
  };
  final line = 'trakrr: $operation failed ($category)';
  if (_seen.add(line)) diagnosticsSink(line);
}
