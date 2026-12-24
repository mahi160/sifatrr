import 'dart:async';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'store.dart';

/// Gives [Artwork] widgets the disk cache.
class Images extends InheritedWidget {
  const Images({
    super.key,
    required this.store,
    required this.client,
    required super.child,
  });

  final Store store;
  final http.Client client;

  static Images of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Images>()!;

  @override
  bool updateShouldNotify(Images old) =>
      old.store != store || old.client != client;
}

/// A remote image kept on disk, so it downloads once.
class CachedImage extends ImageProvider<CachedImage> {
  const CachedImage(this.url, this.store, this.client);

  final String url;
  final Store store;
  final http.Client client;

  @override
  Future<CachedImage> obtainKey(ImageConfiguration configuration) =>
      Future.value(this);

  @override
  ImageStreamCompleter loadImage(
    CachedImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      var bytes = (await store.read('images', url))?.bytes;
      if (bytes == null) {
        final response = await client
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 30));
        if (response.statusCode != 200) {
          throw http.ClientException('HTTP ${response.statusCode}');
        }
        bytes = response.bodyBytes;
        unawaited(store.write('images', url, bytes).catchError((Object _) {}));
      }
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Let a later build try again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is CachedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
