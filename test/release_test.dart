@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _head = 'aaaa', _other = 'bbbb';

/// Stand-ins for everything release.sh runs that could build or publish. Each
/// notes how it was called and answers from files in the folder.
const _stubs = {
  'git': r'''
echo "git $*" >>"$T/log"
case $1 in
  status) cat "$T/dirty" 2>/dev/null ;;
  rev-parse) echo aaaa ;;
  ls-remote) [[ -f $T/tag ]] && printf '%s\trefs/tags/x\n' "$(<"$T/tag")" ;;
  fetch) ;;
  show) cat "$T/previous" ;;
  push) [[ ! -f $T/fail-push ]] ;;
  *) exit 99 ;;
esac
status=$?
[[ $1 == ls-remote ]] && exit 0
exit $status
''',
  'gh': r'''
echo "gh $*" >>"$T/log"
case "$1 $2" in
  "release list") cat "$T/releases" 2>/dev/null; exit 0 ;;
  "release create")
    [[ -f $T/fail-upload ]] && exit 1
    echo aaaa >"$T/tag"
    echo "$(basename "$4") $(($(wc -c <"$4")))" >"$T/assets" ;;
  "release view") [[ -f $T/assets ]] && cat "$T/assets" ;;
  *) exit 99 ;;
esac
''',
  'java': '',
  'flutter': r'''
echo "flutter $*" >>"$T/log"
if [[ $1 == build ]]; then
  mkdir -p build/app/outputs/flutter-apk
  echo apk >build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
fi
''',
};

void main() {
  late Directory folder;

  File file(String name) => File('${folder.path}/$name');

  void write(String name, String body) => file(name)
    ..createSync(recursive: true)
    ..writeAsStringSync(body);

  void executable(String name, String body) {
    write(name, '#!/bin/bash\n$body');
    Process.runSync('chmod', ['+x', file(name).path]);
  }

  setUp(() {
    folder = Directory.systemTemp.createTempSync('release');
    file('release.sh').writeAsStringSync(File('release.sh').readAsStringSync());
    final certificate = RegExp(
      r'^certificate=(\w+)$',
      multiLine: true,
    ).firstMatch(File('release.sh').readAsStringSync())![1];
    executable(
      'sdk/build-tools/37/apksigner',
      'cat "\$T/signer" 2>/dev/null || echo "SHA-256 digest: $certificate"',
    );
    for (final MapEntry(:key, :value) in _stubs.entries) {
      executable('bin/$key', value);
    }
    write('pubspec.yaml', 'version: 1.2.0+5\n');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<ProcessResult> release([List<String> arguments = const []]) =>
      Process.run(
        '/bin/bash',
        ['${folder.path}/release.sh', ...arguments],
        // Nothing of this machine's: no real gh login, no real git remote.
        includeParentEnvironment: false,
        environment: {
          'PATH': '${folder.path}/bin:/usr/bin:/bin',
          'HOME': folder.path,
          'ANDROID_HOME': '${folder.path}/sdk',
          'T': folder.path,
        },
      );

  String log() =>
      file('log').existsSync() ? file('log').readAsStringSync() : '';

  Future<void> refused(String why) async {
    final result = await release();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains(why));
    expect(log(), isNot(contains('gh release create')));
  }

  void released(String tag, int build) {
    write('releases', '$tag\n');
    write('previous', 'version: ${tag.substring(1)}+$build\n');
  }

  test('a first release is published and checked', () async {
    final result = await release();

    expect(result.stderr, isEmpty);
    expect(result.stdout, contains('Released v1.2.0.'));
    expect(log(), contains('gh release create v1.2.0 build/trakrr-1.2.0.apk'));
    expect(log(), contains('--target $_head'));
  });

  test('a preflight builds and publishes nothing', () async {
    final result = await release(['--check']);

    expect(result.stdout, contains('can be released'));
    expect(log(), isNot(contains('flutter')));
    expect(log(), isNot(contains('git push')));
    expect(log(), isNot(contains('gh release create')));
  });

  test('a build is signed and publishes nothing', () async {
    // Even for a version that is already out.
    released('v1.2.0', 5);

    final result = await release(['--build']);

    expect(result.stderr, isEmpty);
    expect(result.stdout, contains('Nothing was published.'));
    expect(log(), contains('flutter build apk'));
    expect(log(), isNot(contains('git push')));
    expect(log(), isNot(contains('gh ')));
  });

  test('a signature that cannot be checked is not called wrong', () async {
    executable('sdk/build-tools/37/apksigner', 'exit 1');

    await refused('could not check');
  });

  test('a malformed version is refused', () async {
    for (final version in ['1..0+5', '.2.0+5', '1.2.0+', '01.2.0+5', '1.2+5']) {
      write('pubspec.yaml', 'version: $version\n');
      await refused('x.y.z+build');
    }
  });

  test('the version and the build must both go up', () async {
    released('v1.2.0', 4);
    await refused('already released');
    released('v1.1.0', 5);
    await refused('build number must be above 5');
    write('previous', 'name: x\n');
    await refused('Cannot read the build number');
  });

  test('uncommitted work is refused', () async {
    write('dirty', ' M lib/main.dart\n');
    await refused('Commit your changes');
  });

  test('a tag on another commit is refused, on this one resumed', () async {
    write('tag', _other);
    await refused('already on another commit');

    write('tag', _head);
    expect((await release()).exitCode, 0);
  });

  test('a release already there is not replaced', () async {
    write('assets', 'trakrr-1.2.0.apk 4\n');
    await refused('exists');
  });

  test('a missing or wrong signer publishes nothing', () async {
    write('signer', 'SHA-256 digest: 0000\n');
    await refused('Not signed with the release key');
    expect(log(), isNot(contains('git push')));

    file('sdk/build-tools/37/apksigner').deleteSync();
    await refused('No apksigner');
  });

  test('a failed push or upload is not called a success', () async {
    write('fail-push', '');
    await refused('nothing was published');

    file('fail-push').deleteSync();
    write('fail-upload', '');
    final result = await release();
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Publishing failed'));
    expect(result.stdout, isNot(contains('Released')));
  });

  test('an upload of the wrong size is not called a success', () async {
    executable(
      'bin/gh',
      _stubs['gh']!.replaceFirst(r'$(($(wc -c <"$4")))', '1'),
    );

    final result = await release();

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('check it'));
  });
}
