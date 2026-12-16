class CoverModel {
  String hash;
  String controlId;
  String coverUrl;
  String zoneName;
  bool isRadio;
  String artist;
  String album;
  String track;
  String status;

  /// Roon reports 'loading' for a short time on every track change, this must
  /// not be treated as paused.
  bool get isPlaying => status == 'playing' || status == 'loading';

  CoverModel({
    required this.hash,
    required this.controlId,
    required this.coverUrl,
    required this.zoneName,
    required this.isRadio,
    required this.artist,
    required this.album,
    required this.track,
    required this.status,
  });
}
