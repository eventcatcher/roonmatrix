import 'package:flutter_test/flutter_test.dart';
import 'package:roonmatrix/data/demo_mode.dart';

void main() {
  setUp(DemoMode.reset);

  Map<String, dynamic> info({String track = 'Real A'}) => {
    'name': 'MacStudio.fritz.box',
    'control_id': 'roon1',
    'channels': <String, dynamic>{
      'roon1': 'Kitchen',
      'Mac-Spotify': 'webserver',
    },
    'app_displaystr': 'Real news headline',
    'roon_playouts': <String, dynamic>{
      'Kitchen': <String, dynamic>{
        'status': 'playing',
        'artist': 'Real Artist',
        'album': 'Real Album',
        'track': track,
        'total': 200,
        'cover': 'http://real/cover',
      },
    },
    'web_playouts': <String, dynamic>{
      'Mac': <dynamic>[
        <String, dynamic>{
          'zone': 'Spotify',
          'status': 'paused',
          'artist': 'Real Artist',
          'album': 'Real Album',
          'track': 'Real B',
        },
        <String, dynamic>{'zone': 'Apple Music', 'status': 'not running'},
      ],
    },
  };

  test('replaces all track data but keeps status and length', () {
    final Map<String, dynamic> data = info();
    DemoMode.apply(data);
    expect(data.toString(), isNot(contains('Real')));
    expect(data['roon_playouts']['Kitchen']['status'], 'playing');
    expect(data['roon_playouts']['Kitchen']['total'], 200);
    expect(data['web_playouts']['Mac'][1].containsKey('cover'), isFalse);
    expect(data['name'], 'MacStudio');
  });

  test('ticker contains playing zones only and marks the active zone', () {
    final Map<String, dynamic> data = info();
    DemoMode.apply(data);
    expect(
      data['app_displaystr'],
      'Now playing: Zone: [*] Kitchen => Artist: "Mira Solenne" / '
      'Album: "Paper Lanterns" / Track: "Lift Off"',
    );
  });

  test('same track keeps its cover, next track gets an unused one', () {
    String cover(Map<String, dynamic> data) =>
        data['roon_playouts']['Kitchen']['cover'];
    final Map<String, dynamic> a = info(), b = info(track: 'Real C');
    final Map<String, dynamic> again = info();
    DemoMode.apply(a);
    DemoMode.apply(b);
    DemoMode.apply(again);
    expect(cover(b), isNot(cover(a)));
    expect(cover(b), isNot(b['web_playouts']['Mac'][0]['cover']));
    expect(cover(again), cover(a));
  });
}
