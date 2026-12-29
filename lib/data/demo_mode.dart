import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DemoTrack {
  final String cover;
  final String artist;
  final String album;
  final String track;

  const DemoTrack(this.cover, this.artist, this.album, this.track);
}

/// Replaces covers and track data with fictional ones, e.g. for promo videos
/// and store screenshots. Devices, zones and playback control stay real.
///
/// Enable with: flutter run --dart-define=DEMO=true
class DemoMode {
  static const bool enabled = bool.fromEnvironment('DEMO');
  static const String language = 'de'; // track info language: de, en

  static const List<DemoTrack> tracks = [
    DemoTrack('paper_lanterns', 'Mira Solenne', 'Paper Lanterns', 'Lift Off'),
    DemoTrack('tidal_glass', 'Harbour Fiction', 'Tidal Glass', 'Slow Current'),
    DemoTrack('neon_orchard', 'Velvet Kilowatt', 'Neon Orchard', 'Afterglow'),
    DemoTrack(
      'quiet_machines',
      'Otto & the Long Waves',
      'Quiet Machines',
      'Clockwork Heart',
    ),
    DemoTrack('northbound', 'Juna Falk', 'Northbound', 'Polar Line'),
    DemoTrack(
      'soft_geometry',
      'Casper Lindquist Trio',
      'Soft Geometry',
      'Blue Triangle',
    ),
    DemoTrack('static_bloom', 'Pixel Aunt', 'Static Bloom', 'Petal Noise'),
    DemoTrack(
      'golden_mile',
      'Rosalind Creed',
      'The Golden Mile',
      'Last Exit Sunrise',
    ),
    DemoTrack(
      'night_bus_radio',
      'Delta Kiosk',
      'Night Bus Radio',
      'Window Seat',
    ),
    DemoTrack('field_notes', 'Wren Holloway', 'Field Notes', 'Tall Grass'),
  ];

  static String _coverBaseUrl = '';
  static int _next = 0;
  static final Map<String, int> _assigned = {}; // key: real track

  /// Serves the bundled covers on the loopback interface, because the app
  /// loads all covers by http url.
  static Future<void> startCoverServer() async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    _coverBaseUrl = 'http://127.0.0.1:${server.port}';
    server.listen((HttpRequest request) async {
      final String name = request.uri.path.replaceAll('/', '');
      try {
        if (!tracks.any((DemoTrack el) => '${el.cover}.jpg' == name)) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          final ByteData data = await rootBundle.load('assets/demo/$name');
          request.response.headers.contentType = ContentType('image', 'jpeg');
          request.response.add(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        }
      } catch (e) {
        debugPrint('DemoMode cover error: $e');
        request.response.statusCode = HttpStatus.internalServerError;
      }
      await request.response.close();
    });
  }

  @visibleForTesting
  static void reset() {
    _next = 0;
    _assigned.clear();
  }

  /// Modifies the device info in place, call it before the info is stored in
  /// the bloc state.
  static void apply(Map<String, dynamic> info) {
    final Map<String, dynamic> roon = info['roon_playouts'] ?? {};
    final Map<String, dynamic> web = info['web_playouts'] ?? {};
    final Map<String, dynamic> channels = info['channels'] ?? {};

    final List<Map<String, dynamic>> zones = [
      for (final dynamic zone in roon.values)
        if (zone is Map<String, dynamic> && _hasTrack(zone)) zone,
      for (final dynamic server in web.values)
        for (final dynamic zone in server as List<dynamic>)
          if (zone is Map<String, dynamic> && _hasTrack(zone)) zone,
    ];

    // resolve known tracks first, so new ones get a cover not visible yet
    final Set<int> used = {
      for (final Map<String, dynamic> zone in zones) ?_assigned[_key(zone)],
    };
    for (final Map<String, dynamic> zone in zones) {
      final int index = _assigned.putIfAbsent(_key(zone), () {
        for (int i = 0; i < tracks.length && used.contains(_next); i++) {
          _next = (_next + 1) % tracks.length;
        }
        final int result = _next;
        _next = (_next + 1) % tracks.length;
        used.add(result);
        return result;
      });
      final DemoTrack demo = tracks[index];
      zone['artist'] = demo.artist;
      zone['album'] = demo.album;
      zone['track'] = demo.track;
      zone['cover'] = '$_coverBaseUrl/${demo.cover}.jpg';
    }

    if (info['name'] is String) {
      info['name'] = (info['name'] as String).split('.').first;
    }

    // rebuild the ticker from the replaced data (without news and weather)
    final String? controlId = info['control_id'];
    final List<String> parts = [];
    for (final MapEntry<String, dynamic> entry in roon.entries) {
      final bool active = channels[controlId] == entry.key;
      _addTickerPart(parts, entry.value, 'Zone: ', entry.key, active);
    }
    for (final MapEntry<String, dynamic> entry in web.entries) {
      for (final dynamic zone in entry.value as List<dynamic>) {
        if (zone == null) continue;
        final bool active = controlId == '${entry.key}-${zone['zone']}';
        final String prefix =
            '${language == 'de' ? 'Quelle' : 'Source'}: ${entry.key} => Zone: ';
        _addTickerPart(parts, zone, prefix, zone['zone'], active);
      }
    }
    info['vertical_output'] = false;
    info['app_displaystr'] = parts.isEmpty
        ? ''
        : '${language == 'de' ? 'Sie hoeren' : 'Now playing'}: ${parts.join(' // ')}';
  }

  static bool _hasTrack(Map<String, dynamic> zone) =>
      '${zone['track'] ?? ''}${zone['artist'] ?? ''}${zone['cover'] ?? ''}'
          .isNotEmpty;

  static String _key(Map<String, dynamic> zone) =>
      '${zone['artist']}|${zone['album']}|${zone['track']}';

  static void _addTickerPart(
    List<String> parts,
    dynamic zone,
    String prefix,
    String zoneName,
    bool active,
  ) {
    if (zone is! Map<String, dynamic> ||
        !_hasTrack(zone) ||
        !['playing', 'loading'].contains(zone['status'])) {
      return;
    }
    final String label = active
        ? prefix.replaceFirst('Zone: ', 'Zone: [*] ')
        : prefix;
    parts.add(
      '$label$zoneName => Artist: "${zone['artist']}" / '
      'Album: "${zone['album']}" / ${language == 'de' ? 'Titel' : 'Track'}: "${zone['track']}"',
    );
  }
}
