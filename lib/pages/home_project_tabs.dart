import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../services/local_store_backend.dart';
import '../services/studio_profile.dart';
import '../theme/qfli_tokens.dart';

/// The project and session scopes Home can list.
///
/// [name] is the stable identifier persisted in `home_project_tabs.json`. Never
/// rename a value: saved orders are read back by identifier and an unknown one
/// is dropped.
enum ProjectScope { all, history, favorite, workspace, cloud, agents, github }

/// The scopes a product offers, in the order Home sorts them by default.
///
/// This is the order the user asked for, then matched to the design preview:
/// history (shown as 全部), workspace, favorite, all (shown as 按语言), cloud,
/// followed by Agents. History remains the first page at launch.
/// The cloud scope is a server feature, so it follows the same switch that hides
/// the server surfaces in general; workspaces are purely local and follow their
/// own opt-out.
List<ProjectScope> defaultProjectScopes(
  StudioProfile? profile, {
  bool githubConnected = false,
  bool showAgents = true,
}) => [
  ProjectScope.history,
  if (profile?.supportsSavedWorkspaces ?? true) ProjectScope.workspace,
  ProjectScope.favorite,
  ProjectScope.all,
  // The scope only appears for networked products, matching the old rule that
  // kept it out of offline-only builds.
  if (profile?.offlineOnly != true) ProjectScope.cloud,
  if (showAgents) ProjectScope.agents,
  if (githubConnected && profile?.offlineOnly != true) ProjectScope.github,
];

/// Folds a saved order and the scopes a product currently offers into the order
/// Home renders.
///
/// Saved identifiers that are unknown, duplicated or unavailable are dropped;
/// every available scope the saved order does not name is appended in default
/// order. An empty (or missing) saved order therefore yields
/// [defaultProjectScopes], and a product that gains or loses a scope never shows
/// a broken bar.
List<ProjectScope> resolveProjectScopes(
  Iterable<ProjectScope> savedOrder,
  List<ProjectScope> available,
) {
  final ordered = <ProjectScope>[];
  for (final scope in savedOrder) {
    if (!available.contains(scope) || ordered.contains(scope)) continue;
    ordered.add(scope);
  }
  for (final scope in available) {
    if (!ordered.contains(scope)) ordered.add(scope);
  }
  return ordered;
}

/// The order to persist after a drag that happened before the saved order was
/// read, folding the drag into it.
///
/// [applied] is the saved order (empty when there is none), [previous] the order
/// that was on screen before the drag, [next] the order the user dragged to and
/// [moved] the scope the user dragged. Every other scope keeps the position it
/// has in [applied] and only [moved] moves, so dragging one tab does not snap
/// the untouched tabs back to the default order on the next start. When the two
/// lists do not differ by exactly that drag, [next] is returned unchanged.
List<ProjectScope> mergeProjectScopeOrder({
  required List<ProjectScope> previous,
  required List<ProjectScope> applied,
  required List<ProjectScope> next,
  required List<ProjectScope> available,
  required ProjectScope moved,
}) {
  if (applied.isEmpty) return next;
  List<ProjectScope> without(List<ProjectScope> scopes) => [
    for (final scope in scopes)
      if (scope != moved) scope,
  ];
  if (!previous.contains(moved) || !next.contains(moved)) return next;
  if (!listEquals(without(previous), without(next))) return next;
  final ordered = without(resolveProjectScopes(applied, available));
  final target = next.indexOf(moved);
  if (target <= 0) {
    ordered.insert(0, moved);
  } else {
    // Keep [moved] right after the neighbour it now follows.
    final after = ordered.indexOf(next[target - 1]);
    ordered.insert(after < 0 ? ordered.length : after + 1, moved);
  }
  return resolveProjectScopes(ordered, available);
}

/// Persists the user's Home tab order.
///
/// One small JSON file behind [LocalStoreBackend], keeping the same layout the
/// other local stores use. The payload is `{"version": 1, "order": [...]}`; a
/// corrupt or older payload is treated as "no saved order" rather than an error,
/// because losing a cosmetic preference must never block Home.
///
/// Home reads the order as soon as [canReadNow] allows it and otherwise on the
/// first drag, so a start whose storage location is already resolved shows the
/// saved order, and a start that is still probing does not wait on it.
class HomeTabOrderStore {
  HomeTabOrderStore({LocalStoreBackend? backend})
    : _backend = backend ?? const LocalFileBackend('home_project_tabs.json');

  static const int schemaVersion = 1;

  final LocalStoreBackend _backend;

  List<ProjectScope> _order = const [];
  bool _workspaceSelected = false;
  Future<void>? _loading;
  Future<void>? _writes;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  /// Whether [load] can read right now instead of starting a storage probe.
  bool get canReadNow => _backend.isReady;

  /// The saved order as far as it could be read; empty before [load] runs.
  List<ProjectScope> get order => List.unmodifiable(_order);

  /// Whether the segment control last showed workspaces (true) or projects
  /// (false). Persisted next to the tab order so the Home segment control can
  /// restore the user's last choice; defaults to projects (false) before
  /// [load] runs and when the saved payload names no value.
  bool get workspaceSelected => _workspaceSelected;

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final payload = await _backend.read();
      if (payload != null) {
        _order = _decode(payload);
        _workspaceSelected = _decodeWorkspaceSelected(payload);
      }
    } catch (_) {
      // A corrupt file only costs the saved order, never the app.
      _order = const [];
      _workspaceSelected = false;
    }
    _loaded = true;
  }

  static List<ProjectScope> _decode(String payload) {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return const [];
    final raw = decoded['order'];
    if (raw is! List) return const [];
    final byName = {for (final scope in ProjectScope.values) scope.name: scope};
    final order = <ProjectScope>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      final scope = byName[entry];
      if (scope == null || order.contains(scope)) continue;
      order.add(scope);
    }
    return order;
  }

  /// Reads the segment flag from [payload]. A missing or non-bool value is
  /// treated as "projects" (false), so an older payload without the field and
  /// a corrupt one both keep working.
  static bool _decodeWorkspaceSelected(String payload) {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return false;
    final raw = decoded['workspaceSelected'];
    return raw is bool ? raw : false;
  }

  /// Encodes the current in-memory state. Both save paths write the whole
  /// payload so neither drops the other's field.
  String _encode() => jsonEncode({
    'version': schemaVersion,
    'order': [for (final scope in _order) scope.name],
    'workspaceSelected': _workspaceSelected,
  });

  /// Replaces the saved order. Later calls win; the intermediate order of a
  /// drag that fires several updates never reaches the disk twice. The segment
  /// flag is preserved.
  Future<void> save(List<ProjectScope> order) {
    _order = List.unmodifiable(order);
    _loaded = true;
    return _enqueueWrite();
  }

  /// Replaces the saved segment flag. Awaits any in-flight [load] first so a
  /// read that started before this call cannot finish afterwards and clobber
  /// the value just saved; the tab order is preserved.
  Future<void> saveWorkspaceSelected(bool value) async {
    if (!_loaded) await load();
    _workspaceSelected = value;
    _loaded = true;
    await _enqueueWrite();
  }

  Future<void> _enqueueWrite() {
    final encoded = _encode();
    final previous = _writes;
    final write = previous == null
        ? _backend.write(encoded)
        : previous
              .catchError((Object _) {})
              .then((_) => _backend.write(encoded));
    return _writes = write;
  }
}

/// The language filter strip above the project list.
///
/// A single horizontal row of chips: 「全部语言」 plus one chip per language the
/// caller offers. The whole strip scrolls sideways when it does not fit. Every
/// chip rounds to the app's single radius (8); the default `FilterChip` shape is
/// a stadium, which design.md forbids, so each chip overrides its shape.
///
/// [selected] is the active language, or an empty string for 「全部语言」.
/// Tapping the active language chip clears it back to empty, matching the
/// behaviour Home already had.
class ProjectFilterChips extends StatelessWidget {
  const ProjectFilterChips({
    super.key,
    required this.languages,
    required this.selected,
    required this.onSelected,
  });

  /// The languages to offer, already scoped to the product by the caller.
  final List<String> languages;

  /// The active language, or empty for no language filter.
  final String selected;

  /// Called with the tapped language, or empty when the filter is cleared.
  final ValueChanged<String> onSelected;

  static final RoundedRectangleBorder _chipShape = RoundedRectangleBorder(
    borderRadius: QfliTokens.radiusAll,
  );

  @override
  Widget build(BuildContext context) {
    final allLabel = StudioLocalizations.of(context).allLanguages;
    Widget chip({
      required String label,
      required bool active,
      required String value,
    }) {
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: FilterChip(
          label: Text(label),
          selected: active,
          shape: _chipShape,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onSelected: (_) => onSelected(value),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          chip(label: allLabel, active: selected.isEmpty, value: ''),
          for (final language in languages)
            chip(
              label: language,
              active: selected == language,
              // Tapping the active chip clears the filter.
              value: selected == language ? '' : language,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Home scope switch + project selection logic (pS wiring contract)
// ---------------------------------------------------------------------------

/// The label Home shows for a scope tab and in the workbench filter menu.
///
/// Home had two copies of this switch (the tab bar and the workbench filter)
/// that disagreed on the workspace label; this is the single source. The
/// workspace label follows the product language instead of a hard-coded
/// 「工作区」.
String projectScopeLabel(StudioLocalizations l10n, ProjectScope scope) {
  return switch (scope) {
    ProjectScope.all => l10n.allProjects,
    ProjectScope.history => l10n.historyProjects,
    ProjectScope.favorite => l10n.favoriteProjects,
    ProjectScope.workspace => l10n.isEnglish ? 'Workspaces' : '工作区',
    ProjectScope.cloud => l10n.cloudProjects,
    ProjectScope.agents => l10n.agentsTab,
    ProjectScope.github => 'GitHub',
  };
}

/// Whether [scope] renders its own page instead of a project list.
///
/// The workspace scope shows saved workspaces and the GitHub scope shows
/// remote repositories; both build their own tab body, so Home must not wrap
/// them in the project list / filter / selection wiring.
bool projectScopeHasOwnList(ProjectScope scope) {
  return scope == ProjectScope.workspace || scope == ProjectScope.github;
}

/// Folds the search box down to the projects whose name or path contains the
/// (case-insensitive) keyword. A blank keyword keeps every project in order.
List<Project> filterProjectsByQuery(Iterable<Project> projects, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return List.of(projects);
  return [
    for (final project in projects)
      if (project.name.toLowerCase().contains(needle) ||
          project.path.toLowerCase().contains(needle))
        project,
  ];
}

/// Keeps only the projects tagged with [language]. An empty language keeps
/// every project, matching the 「全部语言」 chip.
List<Project> filterProjectsByLanguage(
  Iterable<Project> projects,
  String language,
) {
  if (language.isEmpty) return List.of(projects);
  return [
    for (final project in projects)
      if (project.language == language) project,
  ];
}

/// The distinct, non-empty languages across [projects], in first-seen order,
/// to feed the filter strip. Empty languages never produce a chip.
List<String> collectProjectLanguages(Iterable<Project> projects) {
  final languages = <String>[];
  for (final project in projects) {
    final language = project.language;
    if (language.isNotEmpty && !languages.contains(language)) {
      languages.add(language);
    }
  }
  return languages;
}

/// The multi-select model Home's long-press (phone) and ctrl-click / keyboard
/// (desktop) selection share.
///
/// This is the single source of truth for which projects are selected when a
/// merge into a workspace is possible. It is immutable and widget-free so both
/// entry points (a long-press gesture and a keyboard/menu action) drive the
/// same value: a gesture calls [enter], each tap calls [toggle], 「取消」 calls
/// [cancel], and 「合成工作区」 reads [mergeableProjects]. Cloud projects are
/// never selectable: a workspace is local-only, so they drop out of every
/// selection and of [mergeableProjects].
@immutable
class ProjectSelection {
  const ProjectSelection._(this._selectedPaths, this.active);

  /// An empty, inactive selection: no row shows a checkbox.
  const ProjectSelection.idle() : this._(const [], false);

  final List<String> _selectedPaths;

  /// Whether selection mode is on (long-press / keyboard entered it).
  final bool active;

  /// The selected project paths, in the order they were tapped.
  List<String> get selectedPaths => List.unmodifiable(_selectedPaths);

  /// Whether nothing is selected.
  bool get isEmpty => _selectedPaths.isEmpty;

  /// How many projects are selected.
  int get length => _selectedPaths.length;

  bool selects(Project project) => _selectedPaths.contains(project.path);

  /// Enters selection mode, selecting [project]. Calling it while already
  /// active just selects [project] on top of the current selection. Cloud
  /// projects cannot be selected, so they never activate a selection either.
  ProjectSelection enter(Project project) {
    if (project.isCloud) return this;
    if (active) return toggle(project);
    return ProjectSelection._([project.path], true);
  }

  /// Toggles [project]'s membership, preserving tap order. Cloud projects are
  /// never added. A tap that empties the selection stays in selection mode so
  /// the bar keeps showing 「已选 0 个」 until the user cancels.
  ProjectSelection toggle(Project project) {
    if (project.isCloud) return this;
    final paths = List<String>.of(_selectedPaths);
    final index = paths.indexOf(project.path);
    if (index >= 0) {
      paths.removeAt(index);
    } else {
      paths.add(project.path);
    }
    return ProjectSelection._(paths, active);
  }

  /// Leaves selection mode and drops every selection.
  ProjectSelection cancel() => const ProjectSelection.idle();

  /// The selected local projects, in tap order, resolved against [candidates].
  ///
  /// Cloud projects and paths not present in [candidates] drop out, so the
  /// merge never includes a project that cannot join a local workspace.
  List<Project> mergeableProjects(Iterable<Project> candidates) {
    final byPath = {for (final project in candidates) project.path: project};
    return [
      for (final path in _selectedPaths)
        if (byPath[path] case final project? when !project.isCloud) project,
    ];
  }
}
