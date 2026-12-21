import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

/// The settings document sections and its separate About page.
enum SettingsSection {
  configSources,
  liveSources,
  emby,
  cloudAccounts,
  general,
  appearance,
  player,
  shortcuts,
  about,
}

class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.section,
    required this.title,
    required this.description,
    required this.labels,
    required this.anchor,
    required this.focusNode,
  });

  final SettingsSection section;
  final String title, description;
  final List<String> labels;
  final BuildContext anchor;
  final FocusNode focusNode;

  Iterable<String> get text => [title, description, ...labels];
}

/// Index of mounted, explicitly labelled targets; never reads the widget tree
/// for text, and therefore never reads input values or subscription records.
class SettingsSearchIndex extends ChangeNotifier {
  final _entries = <BuildContext, SettingsSearchEntry>{};
  bool _notificationScheduled = false;
  bool _disposed = false;

  Iterable<SettingsSearchEntry> get entries => _entries.values;

  void _register(SettingsSearchEntry entry) {
    final old = _entries[entry.anchor];
    if (old != null &&
        old.section == entry.section &&
        old.title == entry.title &&
        old.description == entry.description &&
        listEquals(old.labels, entry.labels)) {
      return;
    }
    _entries[entry.anchor] = entry;
    _scheduleNotification();
  }

  void _remove(BuildContext anchor) {
    if (_entries.remove(anchor) != null) _scheduleNotification();
  }

  void _scheduleNotification() {
    if (_disposed || _notificationScheduled) return;
    _notificationScheduled = true;
    // Targets can appear/disappear during build or sliver layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notificationScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    super.dispose();
  }
}

class SettingsSearchScope extends InheritedWidget {
  const SettingsSearchScope({
    super.key,
    required this.index,
    required this.section,
    required super.child,
  });

  final SettingsSearchIndex index;
  final SettingsSection section;

  static SettingsSearchScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsSearchScope>();

  @override
  bool updateShouldNotify(SettingsSearchScope oldWidget) =>
      index != oldWidget.index || section != oldWidget.section;
}

/// Marks application-owned copy and the original control it describes.
/// Editable values, environment-specific paths and remote names do not belong
/// in [description] or [labels]. Outside SettingsPage this is a pass-through.
class SettingsSearchTarget extends StatefulWidget {
  const SettingsSearchTarget({
    super.key,
    required this.title,
    this.description = '',
    this.labels = const [],
    required this.child,
  });

  final String title, description;
  final List<String> labels;
  final Widget child;

  @override
  State<SettingsSearchTarget> createState() => _SettingsSearchTargetState();
}

class _SettingsSearchTargetState extends State<SettingsSearchTarget> {
  final _focus = FocusNode(debugLabel: 'Settings search target');
  SettingsSearchIndex? _index;
  SettingsSection? _section;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = SettingsSearchScope._of(context);
    if (_index != scope?.index) _index?._remove(context);
    _index = scope?.index;
    _section = scope?.section;
    _register();
  }

  @override
  void didUpdateWidget(SettingsSearchTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _register();
  }

  void _register() {
    final index = _index;
    final section = _section;
    if (index == null || section == null) return;
    index._register(
      SettingsSearchEntry(
        section: section,
        title: widget.title,
        description: widget.description,
        labels: widget.labels,
        anchor: context,
        focusNode: _focus,
      ),
    );
  }

  @override
  void dispose() {
    _index?._remove(context);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_index == null) return widget.child;
    return ListenableBuilder(
      listenable: _focus,
      child: Focus(focusNode: _focus, skipTraversal: true, child: widget.child),
      builder: (context, child) => DecoratedBox(
        key: const ValueKey('settings-search-target-outline'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: _focus.hasPrimaryFocus
              ? Border.all(
                  color: context.palette.focus,
                  width: AppFocus.ringWidth,
                )
              : null,
        ),
        child: child,
      ),
    );
  }
}

class SettingsSearchQuery {
  SettingsSearchQuery(String text)
    : _terms = text.trim().toLowerCase().split(_whitespace),
      _joined = _normalize(text);

  static final _whitespace = RegExp(r'\s+');
  static String _normalize(String text) =>
      text.toLowerCase().replaceAll(_whitespace, '');

  final List<String> _terms;
  final String _joined;

  bool get isEmpty => _joined.isEmpty;

  bool matches(Iterable<String> text) {
    final labels = text.map(_normalize).toList(growable: false);
    return _terms.every((term) => labels.any((label) => label.contains(term)));
  }

  int rank(String title) {
    final label = _normalize(title);
    if (label == _joined) return 0;
    if (label.startsWith(_joined)) return 1;
    return label.contains(_joined) ? 2 : 3;
  }
}
