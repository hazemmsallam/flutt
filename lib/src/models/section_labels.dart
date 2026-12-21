/// Section IDs identify inventory, never customer-facing labels.
class SectionLabels {
  static String key(String name) => name.trim().toLowerCase();

  SectionLabels(Map<int?, String> sections) {
    final idsByName = <String, List<int>>{};
    for (final entry in sections.entries) {
      final id = entry.key;
      final name = key(entry.value);
      if (id == null || name.isEmpty) continue;
      idsByName.putIfAbsent(name, () => []).add(id);
    }
    for (final ids in idsByName.values) {
      if (ids.length < 2) continue;
      for (final id in ids) {
        _sharedNames[id] = sections[id]!.trim();
      }
    }
  }

  final _sharedNames = <int, String>{};

  String call(int? id, String name) => name.trim();

  String seat(int? id, String label) =>
      _sharedNames.containsKey(id) ? '${_sharedNames[id]} · $label' : label;
}
