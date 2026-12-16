/// Tracks a zone switch requested by the user until the device confirms it.
///
/// The device delivers queued info snapshots which can be older than the
/// switch and still contain the previous control_id. Without this guard such a
/// snapshot would temporarily reset the selection to the previous zone.
class PendingZoneSwitch {
  static const Duration holdDuration = Duration(seconds: 15);

  final String controlId;

  /// last control_id reported by the device, used if the switch fails
  dynamic deviceControlId;

  bool _acknowledged = false;
  DateTime _expiresAt;

  PendingZoneSwitch({
    required this.controlId,
    required this.deviceControlId,
    DateTime? now,
  }) : _expiresAt = (now ?? DateTime.now()).add(holdDuration);

  /// The device accepted the request, snapshots may still be outdated.
  void acknowledge({DateTime? now}) {
    _acknowledged = true;
    _expiresAt = (now ?? DateTime.now()).add(holdDuration);
  }

  /// Keeps the requested zone in [info] while the switch is pending.
  /// Returns true if the switch is finished and the guard can be removed.
  ///
  /// [ordered] is true for websocket data: these snapshots arrive in order, so
  /// no outdated one follows a confirming one. A REST response can overtake
  /// queued websocket snapshots and therefore never confirms the switch.
  bool apply({
    required Map<String, dynamic> info,
    required bool ordered,
    DateTime? now,
  }) {
    if (!(now ?? DateTime.now()).isBefore(_expiresAt)) {
      return true; // give up, the device state wins
    }

    deviceControlId = info['control_id'];
    if (deviceControlId == controlId) {
      return ordered && _acknowledged;
    }

    info['control_id'] = controlId;
    return false;
  }
}
