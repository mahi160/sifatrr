/// A movie or show as Radarr/Sonarr describe it. [raw] is kept whole because
/// adding a title means posting that same object back.
class Media {
  Media(this.raw, {required this.isMovie});

  final Map<String, dynamic> raw;
  final bool isMovie;

  String get title => raw['title'] as String? ?? 'Untitled';
  String get overview => raw['overview'] as String? ?? '';
  bool get inLibrary => (raw['id'] as int? ?? 0) > 0;

  int? get year {
    final year = raw['year'] as int? ?? 0;
    return year > 0 ? year : null;
  }

  String? get imdbId {
    final id = raw['imdbId'] as String? ?? '';
    return id.isEmpty ? null : id;
  }

  String? get poster {
    for (final image in raw['images'] as List? ?? const []) {
      if (image['coverType'] == 'poster' && image['remoteUrl'] != null) {
        return image['remoteUrl'] as String;
      }
    }
    return raw['remotePoster'] as String?;
  }

  String? get rating {
    final ratings = raw['ratings'] as Map? ?? const {};
    String? format(String label, Object? value) =>
        value is num && value > 0 ? '$label ${value.toStringAsFixed(1)}' : null;
    if (!isMovie) return format('Rating', ratings['value']);
    return format('IMDb', ratings['imdb']?['value']) ??
        format('TMDB', ratings['tmdb']?['value']);
  }

  /// Download state of a title that is already in the library.
  String get status {
    if (isMovie) {
      if (raw['hasFile'] == true) return 'Downloaded';
      if (raw['monitored'] != true) return 'Not monitored';
      return raw['isAvailable'] == false ? 'Not released' : 'Missing';
    }
    final stats = raw['statistics'] as Map?;
    // Sonarr's calendar sends shows without counts.
    if (stats == null) return '';
    return '${stats['episodeFileCount'] ?? 0} of '
        '${stats['episodeCount'] ?? 0} episodes';
  }
}
