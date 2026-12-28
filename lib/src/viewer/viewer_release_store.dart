import 'package:shared_preferences/shared_preferences.dart';

/// Installation-wide version record, shared by all venue sessions and signing keys.
class ViewerReleaseStore {
  const ViewerReleaseStore();
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static const _record = 'ticketing.viewer.v1.release';
  static Future<void> _queue = Future.value();

  // Serialize concurrent map opens. Persist version and digest together across
  // key rotations. An existing release number may never identify new bytes.
  Future<void> remember(int version, String digest) {
    final update = _queue.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final last = prefs.getString(_record);
      final value = '$version:$digest';
      if (last == value) return;
      if (last != null) {
        final parts = last.split(':');
        if (parts.length != 2 ||
            !_hash.hasMatch(parts.last) ||
            version <= int.parse(parts.first)) {
          throw const FormatException('viewer rollback');
        }
      }
      if (!await prefs.setString(_record, value)) {
        throw const FormatException('viewer storage');
      }
    });
    _queue = update.catchError((Object _) {});
    return update;
  }
}
