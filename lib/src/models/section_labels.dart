/// A presentation-only index. Repeated seats/tickets in a single section
/// don't constitute a naming conflict. Never send these labels back as names.
class SectionLabels {
  SectionLabels(Map<int?, String> sections) {
    final idsByName = <String, List<int>>{};
    for (final entry in sections.entries) {
      final id = entry.key;
      final name = entry.value.trim().toLowerCase();
      if (id == null || name.isEmpty) continue;
      idsByName.putIfAbsent(name, () => []).add(id);
    }
    for (final ids in idsByName.values) {
      if (ids.length < 2) continue;
      for (final id in ids) {
        _disambiguated[id] = '${sections[id]!.trim()} #$id';
      }
    }
  }

  final _disambiguated = <int, String>{};

  String call(int? id, String name) => _disambiguated[id] ?? name;

  String seat(int? id, String label) =>
      _disambiguated.containsKey(id) ? '${_disambiguated[id]} · $label' : label;
}
