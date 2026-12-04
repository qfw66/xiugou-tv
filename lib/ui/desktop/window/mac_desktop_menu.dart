import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

const macDesktopMenuChannel = MethodChannel('xiugou/macos_menu');

class MacDesktopMenu extends StatefulWidget {
  const MacDesktopMenu({
    super.key,
    required this.modalOpen,
    required this.child,
    this.onSettings,
    this.onAbout,
    this.onSearch,
  });

  final ValueListenable<bool> modalOpen;
  final VoidCallback? onSettings, onAbout, onSearch;
  final Widget child;

  @override
  State<MacDesktopMenu> createState() => _MacDesktopMenuState();
}

class _MacDesktopMenuState extends State<MacDesktopMenu> {
  List<String>? _published;
  Brightness? _brightness;

  Map<String, VoidCallback?> get _commands => {
    'settings': widget.onSettings,
    'about': widget.onAbout,
    'search': widget.onSearch,
  };

  @override
  void initState() {
    super.initState();
    widget.modalOpen.addListener(_publish);
    macDesktopMenuChannel.setMethodCallHandler(_dispatch);
    _publish();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    if (_brightness == brightness) return;
    _brightness = brightness;
    unawaited(
      macDesktopMenuChannel.invokeMethod<void>(
        'setAppearance',
        brightness == Brightness.dark,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant MacDesktopMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.modalOpen != widget.modalOpen) {
      oldWidget.modalOpen.removeListener(_publish);
      widget.modalOpen.addListener(_publish);
    }
    _publish();
  }

  void _publish() {
    final enabled = widget.modalOpen.value
        ? <String>[]
        : [
            for (final entry in _commands.entries)
              if (entry.value != null) entry.key,
          ];
    if (listEquals(_published, enabled)) return;
    _published = enabled;
    unawaited(
      macDesktopMenuChannel.invokeMethod<void>('setEnabledCommands', enabled),
    );
  }

  Future<void> _dispatch(MethodCall call) async {
    if (!mounted || widget.modalOpen.value) return;
    _commands[call.method]?.call();
  }

  @override
  void dispose() {
    widget.modalOpen.removeListener(_publish);
    macDesktopMenuChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
