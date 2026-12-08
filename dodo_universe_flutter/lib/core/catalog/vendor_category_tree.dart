class VendorCategoryOption {
  final String id;
  final String mainServiceId;
  final String? parentId;
  final String name;
  final String description;
  final String path;
  final int depth;
  final int sortOrder;
  final int listingCount;
  final bool isActive;
  final Map<String, dynamic> raw;

  const VendorCategoryOption({
    required this.id,
    required this.mainServiceId,
    required this.parentId,
    required this.name,
    required this.description,
    required this.path,
    required this.depth,
    required this.sortOrder,
    required this.listingCount,
    required this.isActive,
    required this.raw,
  });
}

/// Builds a depth-first ordered list of vendor categories with indentation
/// depth and full breadcrumb path (`Root › Subgroup › Leaf`), scoped optionally
/// to [mainServiceId].
List<VendorCategoryOption> buildVendorCategoryOptions(
  List<Map<String, dynamic>> categories, {
  String? mainServiceId,
  Set<String>? excludeSubtreeRootIds,
}) {
  final filtered = categories.where((c) {
    if (mainServiceId != null &&
        mainServiceId.isNotEmpty &&
        c['main_service_id']?.toString() != mainServiceId) {
      return false;
    }
    return (c['id']?.toString() ?? '').isNotEmpty;
  }).toList();

  final byParent = <String, List<Map<String, dynamic>>>{};
  final allIds = <String>{};
  for (final c in filtered) {
    allIds.add(c['id'].toString());
  }
  for (final c in filtered) {
    final rawParent = c['parent_id']?.toString();
    final key =
        (rawParent == null || rawParent.isEmpty || !allIds.contains(rawParent))
            ? '__root__'
            : rawParent;
    byParent.putIfAbsent(key, () => []).add(c);
  }
  for (final list in byParent.values) {
    list.sort((a, b) {
      final sa = (a['sort_order'] as num?)?.toInt() ?? 0;
      final sb = (b['sort_order'] as num?)?.toInt() ?? 0;
      if (sa != sb) return sa.compareTo(sb);
      return (a['name']?.toString() ?? '')
          .toLowerCase()
          .compareTo((b['name']?.toString() ?? '').toLowerCase());
    });
  }

  final out = <VendorCategoryOption>[];
  final visited = <String>{};

  void walk(String parentKey, int depth, String prefix) {
    final children = byParent[parentKey] ?? const [];
    for (final c in children) {
      final id = c['id'].toString();
      if (!visited.add(id)) continue;
      if (excludeSubtreeRootIds != null && excludeSubtreeRootIds.contains(id)) {
        continue;
      }
      final name = c['name']?.toString() ?? 'Group';
      final path = prefix.isEmpty ? name : '$prefix › $name';
      out.add(VendorCategoryOption(
        id: id,
        mainServiceId: c['main_service_id']?.toString() ?? '',
        parentId: c['parent_id']?.toString(),
        name: name,
        description: c['description']?.toString() ?? '',
        path: path,
        depth: depth,
        sortOrder: (c['sort_order'] as num?)?.toInt() ?? 0,
        listingCount: (c['listing_count'] as num?)?.toInt() ?? 0,
        isActive: c['is_active'] != false,
        raw: c,
      ));
      walk(id, depth + 1, path);
    }
  }

  walk('__root__', 0, '');
  return out;
}

/// Collects [rootId] and all its descendant category IDs in [categories].
Set<String> collectVendorCategorySubtreeIds(
  List<Map<String, dynamic>> categories,
  String rootId,
) {
  final byParent = <String, List<String>>{};
  for (final c in categories) {
    final id = c['id']?.toString() ?? '';
    final pid = c['parent_id']?.toString() ?? '';
    if (id.isNotEmpty && pid.isNotEmpty) {
      byParent.putIfAbsent(pid, () => []).add(id);
    }
  }
  final result = <String>{};
  void visit(String id) {
    if (!result.add(id)) return;
    for (final child in byParent[id] ?? const <String>[]) {
      visit(child);
    }
  }

  visit(rootId);
  return result;
}
