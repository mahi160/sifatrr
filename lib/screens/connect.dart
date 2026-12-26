import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../jellyfin.dart';
import '../theme.dart';

typedef Fields = Map<String, TextEditingController>;

/// A settings input with a leading icon.
class ServerField extends StatelessWidget {
  const ServerField(
    this.controller,
    this.label, {
    super.key,
    required this.icon,
    this.hint,
    this.secret = false,
    this.address = false,
  });

  final TextEditingController? controller;
  final String label;
  final IconData icon;
  final String? hint;
  final bool secret;

  /// Says under the field what is wrong with an address, or how it travels.
  final bool address;

  static String? _transport(String input) {
    final url = normalizeUrl(input);
    if (url.isEmpty) return null;
    if (url.toLowerCase().startsWith('https:')) return 'HTTPS: encrypted';
    return isEncrypted(url)
        ? 'Tailscale address: encrypted only while Tailscale is on'
        : 'Plain HTTP: not encrypted';
  }

  Widget _field(String? error, String? help) => TextField(
    controller: controller,
    obscureText: secret,
    autocorrect: false,
    enableSuggestions: false,
    textInputAction: TextInputAction.next,
    keyboardType: secret ? null : TextInputType.url,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, size: 20),
      errorText: error,
      errorMaxLines: 3,
      helperText: help,
      helperMaxLines: 3,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: address
          ? ValueListenableBuilder(
              valueListenable: controller!,
              builder: (context, value, _) {
                final error = urlProblem(value.text);
                return _field(
                  error,
                  error == null ? _transport(value.text) : null,
                );
              },
            )
          : _field(null, null),
    );
  }
}

/// What is wrong with either of a server's addresses.
String? addressProblem(Fields fields, String prefix) => [
  for (final key in ['${prefix}Url', '${prefix}AltUrl'])
    urlProblem(fields[key]!.text),
].nonNulls.firstOrNull;

/// The two addresses every server has.
List<Widget> addressFields(
  Fields fields,
  String name,
  String prefix,
  int port,
) {
  return [
    ServerField(
      fields['${prefix}Url'],
      '$name address',
      icon: Icons.lan_outlined,
      hint: '192.168.1.10:$port',
      address: true,
    ),
    ServerField(
      fields['${prefix}AltUrl'],
      '$name Tailscale address (optional)',
      icon: Icons.vpn_lock_outlined,
      hint: '100.x.y.z:$port',
      address: true,
    ),
    const Padding(
      padding: EdgeInsets.only(bottom: 12),
      child: Text(
        'With both, the encrypted address is used. The plain one is used if '
        'that does not answer, or takes 1.5 seconds longer.',
        style: TextStyle(color: muted, fontSize: 12),
      ),
    ),
  ];
}

List<Widget> arrFields(Fields fields, String name, String prefix, int port) => [
  ...addressFields(fields, name, prefix, port),
  ServerField(
    fields['${prefix}Key'],
    '$name API key',
    icon: Icons.key_outlined,
    secret: true,
  ),
];

/// Signs in with a Quick Connect code, or a password that is not kept.
class JellyfinSignIn extends StatefulWidget {
  const JellyfinSignIn({
    super.key,
    required this.fields,
    required this.client,
    required this.version,
    required this.onSignedIn,
    this.current,
  });

  final Fields fields;
  final http.Client client;
  final String version;

  /// The token is in [fields] by the time this runs.
  final VoidCallback onSignedIn;

  /// False once the page has moved on, though this may still be fading out.
  final bool Function()? current;

  @override
  State<JellyfinSignIn> createState() => _JellyfinSignInState();
}

enum _Mode { start, code, password }

class _JellyfinSignInState extends State<JellyfinSignIn> {
  static const _every = Duration(seconds: 3);

  /// How many times approval is asked for before giving up: five minutes.
  static const _patience = 100;

  _Mode _mode = _Mode.start;
  String _code = '';
  String? _error;
  bool _busy = false;
  Timer? _poll;
  // Counts attempts, so that an answer to an abandoned one is dropped.
  int _attempt = 0;
  final _user = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _poll?.cancel();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Jellyfin _server() {
    final id = widget.fields['deviceId']!.text;
    return Jellyfin(
      urls: [
        widget.fields['jellyfinUrl']!.text,
        widget.fields['jellyfinAltUrl']!.text,
      ],
      token: '',
      userId: '',
      deviceId: id.isEmpty ? 'trakrr' : id,
      version: widget.version,
      client: widget.client,
    );
  }

  void _done(JellyfinSession session) {
    _poll?.cancel();
    widget.fields['jellyfinToken']!.text = session.token;
    widget.fields['jellyfinUserId']!.text = session.userId;
    widget.fields['jellyfinUser']!.text = session.userName;
    widget.onSignedIn();
  }

  List<String> get _addresses => [
    for (final key in ['jellyfinUrl', 'jellyfinAltUrl'])
      normalizeUrl(widget.fields[key]!.text),
  ];

  void _switch(_Mode mode) {
    _attempt++;
    _poll?.cancel();
    setState(() {
      _mode = mode;
      _error = null;
      _busy = false;
    });
  }

  /// [action] is told whether its answer is still wanted: same attempt, same
  /// server, same page.
  Future<void> _try(
    Future<void> Function(bool Function() wanted) action,
  ) async {
    if (addressProblem(widget.fields, 'jellyfin') case final problem?) {
      setState(() => _error = problem);
      return;
    }
    final attempt = ++_attempt;
    final addresses = _addresses;
    bool wanted() =>
        mounted &&
        attempt == _attempt &&
        listEquals(addresses, _addresses) &&
        (widget.current?.call() ?? true);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(wanted);
    } catch (e) {
      if (mounted && attempt == _attempt) {
        _poll?.cancel();
        setState(() {
          _error = '$e';
          if (_mode == _Mode.code) _mode = _Mode.start;
        });
      }
    }
    if (mounted && attempt == _attempt) setState(() => _busy = false);
  }

  Future<void> _quickConnect() => _try((wanted) async {
    final server = _server();
    if (!await server.quickConnectEnabled()) {
      if (wanted()) {
        setState(() {
          _mode = _Mode.password;
          _error = 'Quick Connect is off on this server.';
        });
      }
      return;
    }
    if (!wanted()) return;
    final request = await server.startQuickConnect();
    if (!wanted()) return;
    setState(() {
      _mode = _Mode.code;
      _code = request.code;
    });
    var checking = false;
    var checks = 0;
    _poll?.cancel();
    _poll = Timer.periodic(_every, (poll) async {
      if (++checks > _patience) {
        poll.cancel();
        setState(() {
          _mode = _Mode.start;
          _error =
              'The code was not approved in time. Start again for a new one.';
        });
        return;
      }
      if (checking) return;
      checking = true;
      // Cancel may be tapped while the server is answering.
      try {
        bool approved = false;
        try {
          approved = await server.quickConnectApproved(request.secret);
          if (poll.isActive) setState(() => _error = null);
        } on NetworkException {
          // Likely while the user is over in Jellyfin; ask again.
          if (poll.isActive) {
            setState(() => _error = 'Cannot reach Jellyfin. Still trying.');
          }
        }
        if (approved && poll.isActive && wanted()) {
          final session = await server.finishQuickConnect(request.secret);
          if (poll.isActive && wanted()) _done(session);
        }
      } catch (e) {
        if (mounted && poll.isActive) {
          poll.cancel();
          setState(() {
            _mode = _Mode.start;
            _error = '$e';
          });
        }
      }
      checking = false;
    });
  });

  Future<void> _signIn() => _try((wanted) async {
    final session = await _server().signIn(_user.text.trim(), _password.text);
    if (wanted()) _done(session);
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mode != _Mode.code)
          ...addressFields(widget.fields, 'Jellyfin', 'jellyfin', 8096),
        if (_mode == _Mode.password) ...[
          ServerField(_user, 'Username', icon: Icons.person_outline),
          ServerField(
            _password,
            'Password',
            icon: Icons.lock_outline,
            secret: true,
          ),
        ],
        if (_mode == _Mode.code) _codeCard(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_mode == _Mode.start) ...[
          FilledButton.icon(
            onPressed: _busy ? null : _quickConnect,
            icon: const Icon(Icons.pin_outlined),
            label: const Text('Sign in with Quick Connect'),
          ),
          TextButton(
            onPressed: () => _switch(_Mode.password),
            child: const Text('Use a password instead'),
          ),
        ],
        if (_mode == _Mode.password) ...[
          FilledButton.icon(
            onPressed: _busy ? null : _signIn,
            icon: const Icon(Icons.login),
            label: const Text('Sign in'),
          ),
          TextButton(
            onPressed: () => _switch(_Mode.start),
            child: const Text('Use Quick Connect instead'),
          ),
        ],
      ],
    );
  }

  Widget _codeCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(
            _code,
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
              color: accent,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'In Jellyfin, open your profile, choose Quick Connect and enter '
            'this code.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          TextButton(
            onPressed: () => _switch(_Mode.start),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
