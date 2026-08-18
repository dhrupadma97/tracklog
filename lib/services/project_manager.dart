import 'package:flutter/foundation.dart';

import 'supabase_service.dart';

/// Global project context manager.
/// Holds the currently active project key and broadcasts changes.
class ProjectManager extends ChangeNotifier {
  static final ProjectManager _instance = ProjectManager._();
  static ProjectManager get instance => _instance;
  ProjectManager._();

  /// The PoCs this build ships with, in display order.
  static const knownProjects = <String>[
    'Mahindra EV PoC',
    'Mahindra ICE PoC',
    'Hyundai PoC',
  ];

  List<String>? _available;

  /// Every project worth offering in a picker.
  ///
  /// The built-in list plus any other `project_name` already on a session, so
  /// a PoC opened since this build was cut still appears rather than being
  /// silently unselectable. Falls back to [knownProjects] when the lookup
  /// fails — a picker with the usual options beats an empty one.
  Future<List<String>> availableProjects({bool refresh = false}) async {
    if (_available != null && !refresh) return _available!;
    final names = <String>[...knownProjects];
    try {
      final rows = await SupabaseService.instance.client
          .from('engineer_sessions')
          .select('project_name');
      for (final r in rows as List) {
        final raw = (r['project_name'] as String?)?.trim() ?? '';
        // Empty and 'General' both mean Mahindra EV PoC, which is already in.
        if (raw.isEmpty || raw.toLowerCase() == 'general') continue;
        if (names.any((n) => n.toLowerCase() == raw.toLowerCase())) continue;
        names.add(raw);
      }
    } catch (_) {
      return knownProjects;
    }
    _available = names;
    return names;
  }

  String _activeProject = 'Mahindra EV PoC';
  String get activeProject => _activeProject;

  /// Normalised key (lowercase, trimmed)
  String get activeKey => _activeProject.toLowerCase().trim();

  void setProject(String project) {
    if (_activeProject != project) {
      _activeProject = project;
      notifyListeners();
    }
  }

  /// Returns true if a session should be shown for the current project.
  /// General/empty project_name sessions always belong to Mahindra EV PoC.
  bool sessionBelongsToProject(String? sessionProjectName) {
    final raw = (sessionProjectName ?? '').trim();
    // Empty/General → Mahindra EV PoC
    if (raw.isEmpty || raw.toLowerCase() == 'general') {
      return activeKey == 'mahindra ev poc';
    }
    return raw.toLowerCase() == activeKey;
  }
}
