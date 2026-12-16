import 'package:flutter_test/flutter_test.dart';
import 'package:roonmatrix/data/main_repository.dart';

void main() {
  final MainRepository repository = MainRepository();

  Map<String, dynamic> info({String? roonStatus, required String playmode}) => {
    'control_id': 'roon1',
    'channels': <String, dynamic>{
      'roon1': 'Kitchen',
      'Mac-Apple Music': 'webserver',
    },
    'playmode': <String, dynamic>{
      'roon1': playmode,
      'Mac-Apple Music': playmode,
    },
    'roon_playouts': <String, dynamic>{
      if (roonStatus != null) 'Kitchen': {'status': roonStatus},
    },
    'web_playouts': <String, dynamic>{
      'Mac': [
        {'zone': 'Apple Music', 'status': 'playing'},
      ],
    },
  };

  test('roon zone uses the status, not an early playmode', () {
    for (final String status in ['playing', 'loading']) {
      expect(
        repository.getIdleMode(
          info: info(roonStatus: status, playmode: 'stop'),
        ),
        isFalse,
      );
    }
    expect(
      repository.getIdleMode(
        info: info(roonStatus: 'paused', playmode: 'play'),
      ),
      isTrue,
    );
  });

  test('roon zone without status falls back to playmode', () {
    expect(repository.getIdleMode(info: info(playmode: 'stop')), isTrue);
    expect(repository.getIdleMode(info: info(playmode: 'play')), isFalse);
  });

  test('web zone uses playmode, the status can be outdated', () {
    expect(
      repository.getIdleMode(
        info: info(roonStatus: 'playing', playmode: 'stop'),
        controlId: 'Mac-Apple Music',
      ),
      isTrue,
    );
  });
}
