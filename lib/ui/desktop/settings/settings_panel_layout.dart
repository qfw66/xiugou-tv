part of 'settings_page.dart';

/// 分区内容；独立宿主自带滚动，设置中心内由正文统一滚动。
class _PanelScaffold extends StatelessWidget {
  const _PanelScaffold({
    required this.title,
    required this.subtitle,
    this.actions = const [],
    this.sourceSection = false,
    required this.children,
  });

  final String title, subtitle;
  final List<Widget> actions, children;
  final bool sourceSection;

  @override
  Widget build(BuildContext context) {
    final scope = _SettingsSectionScope.maybeOf(context);
    final glass = context.isGlass;
    final heading = _PanelTitle(title);
    final description = Text(
      subtitle,
      style: TextStyle(
        fontSize: glass ? 13 : AppType.body,
        color: context.palette.t2,
      ),
    );
    final toolbar = actions.isEmpty
        ? null
        : Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: actions,
          );
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        const SizedBox(height: AppSpacing.xs),
        if (sourceSection)
          SettingsSearchTarget(
            title: title,
            description: subtitle,
            child: description,
          )
        else
          description,
      ],
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    Widget frame(Widget child) {
      if (glass) {
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: SettingsPane.gutter(context)),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: sourceSection ? 966 : 890),
              child: child,
            ),
          ),
        );
      }
      if (!sourceSection) return scope?.frame(child) ?? child;
      final content = Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: child,
        ),
      );
      if (scope == null) return content;
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: scope.inset == AppSpacing.lg
              ? AppSpacing.lg
              : AppSpacing.page,
        ),
        child: content,
      );
    }

    Widget headingWithActions(Widget text) => toolbar == null
        ? text
        : LayoutBuilder(
            builder: (context, constraints) {
              final titleSize = MediaQuery.textScalerOf(
                context,
              ).scale(AppType.h1);
              if (constraints.maxWidth < 13 * titleSize) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [text, const SizedBox(height: 8), toolbar],
                );
              }
              return Row(
                crossAxisAlignment: sourceSection && !glass
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Expanded(child: text),
                  const SizedBox(width: 16),
                  toolbar,
                ],
              );
            },
          );
    if (scope != null) {
      final header = glass
          ? KeyedSubtree(
              key: scope.header,
              child: frame(_GlassHeading(child: headingWithActions(heading))),
            )
          : ColoredBox(
        key: scope.header,
        color: context.palette.bg,
        child: frame(
          Padding(
            padding: EdgeInsets.only(
              top: AppSpacing.xl,
              bottom: sourceSection ? AppSpacing.xl : AppSpacing.sm,
            ),
            child: headingWithActions(sourceSection ? titleBlock : heading),
          ),
        ),
      );
      return SliverMainAxisGroup(
        key: scope.anchor,
        slivers: [
          if (glass && scope.pinHeader)
            SliverLayoutBuilder(
              builder: (context, constraints) => PinnedHeaderSliver(
                child: ColoredBox(
                  color: constraints.scrollOffset > .5
                      ? context.palette.bg
                      : Colors.transparent,
                  child: header,
                ),
              ),
            )
          else if (scope.pinHeader)
            PinnedHeaderSliver(child: header)
          else
            SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(
            child: frame(
              Padding(
                padding: EdgeInsets.only(bottom: glass ? 28 : AppSpacing.page),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (glass)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 7, 4, 17),
                        child: sourceSection
                            ? SettingsSearchTarget(
                                title: title,
                                description: subtitle,
                                child: description,
                              )
                            : description,
                      )
                    else if (!sourceSection) ...[
                      description,
                      const SizedBox(height: AppSpacing.xl),
                    ],
                    body,
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }
    return SingleChildScrollView(
      primary: false,
      padding: EdgeInsets.fromLTRB(
        sourceSection ? 16 : 0,
        24,
        sourceSection ? 16 : 0,
        48,
      ),
      child: frame(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sourceSection)
              headingWithActions(titleBlock)
            else ...[
              titleBlock,
              if (toolbar != null) ...[const SizedBox(height: 8), toolbar],
            ],
            const SizedBox(height: AppSpacing.xl),
            body,
          ],
        ),
      ),
    );
  }
}

/// The rail belongs to the history block, never to the cards below it.
class _SourceManagementLayout extends StatelessWidget {
  const _SourceManagementLayout({required this.rail, required this.collection});
  final Widget rail, collection;

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final scope = _SettingsSectionScope.maybeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = glass
            ? SettingsPane.widthOf(context) > 780 && constraints.maxWidth >= 680
            : constraints.maxWidth >= 540;
        final header = scope?.header;
        return Flex(
          direction: sideBySide ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (header != null)
              _InlineSourceRail(
                pin: sideBySide && scope!.pinHeader,
                header: header,
                child: rail,
              )
            else
              rail,
            SizedBox.square(
              dimension: glass ? (SettingsPane.widthOf(context) > 905 ? 14 : 10) : 16,
            ),
            Flexible(
              flex: sideBySide ? 1 : 0,
              child: SizedBox(width: constraints.maxWidth, child: collection),
            ),
          ],
        );
      },
    );
  }
}

class _InlineSourceRail extends SingleChildRenderObjectWidget {
  const _InlineSourceRail({
    required this.pin,
    required this.header,
    required super.child,
  });

  final bool pin;
  final GlobalKey header;

  @override
  _RenderInlineSourceRail createRenderObject(BuildContext context) =>
      _RenderInlineSourceRail(pin, header);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderInlineSourceRail renderObject,
  ) {
    renderObject.pin = pin;
  }
}

class _RenderInlineSourceRail extends RenderProxyBox {
  _RenderInlineSourceRail(this._pin, this._header);

  final GlobalKey _header;

  bool _pin;
  set pin(bool value) {
    if (_pin == value) return;
    _pin = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  Offset get _paintOffset {
    final row = parent;
    if (!_pin || !hasSize || row is! RenderBox || !row.hasSize) {
      return Offset.zero;
    }
    final limit = row.size.height - size.height;
    final rawViewport = RenderAbstractViewport.maybeOf(this);
    if (limit <= 0 || rawViewport is! RenderBox) return Offset.zero;
    final viewport = rawViewport as RenderBox;
    if (!viewport.hasSize) return Offset.zero;
    final headerBox = _header.currentContext?.findRenderObject();
    final headerHeight = headerBox is RenderBox && headerBox.hasSize
        ? headerBox.size.height
        : 0.0;
    if (headerHeight + size.height > viewport.size.height) return Offset.zero;
    final top = localToGlobal(Offset.zero, ancestor: viewport).dy;
    return Offset(0, (headerHeight - top).clamp(0.0, limit));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset + _paintOffset);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _paintOffset,
        position: position,
        hitTest: (result, position) =>
            super.hitTest(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _paintOffset.dy, 0, 1);
}

class _PanelTitle extends StatelessWidget {
  const _PanelTitle(this.title, {this.focusNode});

  final String title;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final node = focusNode ?? _SettingsSectionScope.maybeOf(context)?.node;
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: TextStyle(
          fontSize: context.isGlass
              ? (SettingsPane.narrow(context) ? 21 : 25)
              : AppType.h1,
          height: context.isGlass ? 1.4 : null,
          letterSpacing: context.isGlass ? .35 : null,
          fontWeight: FontWeight.w600,
          color: context.palette.t1,
        ),
      ),
    );
    return node == null ? heading : Focus(focusNode: node, child: heading);
  }
}

class _SettingsScrollbar extends StatelessWidget {
  const _SettingsScrollbar({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: controller,
      thumbVisibility: true,
      interactive: true,
      child: child,
    ),
  );
}

class _SettingsControlsTheme extends StatelessWidget {
  const _SettingsControlsTheme({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        sliderTheme: theme.sliderTheme.copyWith(
          activeTrackColor: p.ink,
          inactiveTrackColor: p.ctl,
          thumbColor: p.t1,
          disabledActiveTrackColor: p.t3,
          disabledInactiveTrackColor: p.lineStrong,
          disabledThumbColor: p.t3,
          activeTickMarkColor: p.bg,
          inactiveTickMarkColor: p.t1,
          trackGap: 10,
          trackShape: _SettingsSliderTrack(p),
          thumbShape: _SettingsSliderThumb(p),
        ),
        scrollbarTheme: theme.scrollbarTheme.copyWith(
          thickness: WidgetStatePropertyAll(context.isGlass ? 5 : 8),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.dragged)) return p.t1;
            if (states.contains(WidgetState.hovered)) return p.t2;
            return p.t3;
          }),
        ),
        switchTheme: theme.switchTheme.copyWith(
          thumbColor: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            if (states.contains(WidgetState.disabled)) {
              return selected ? p.s1 : p.ctl;
            }
            return selected ? p.onSelectionInk : p.t2;
          }),
          trackColor: WidgetStateProperty.resolveWith((states) {
            if (!states.contains(WidgetState.selected)) return p.s2;
            return states.contains(WidgetState.disabled) ? p.ctl : p.ink;
          }),
          trackOutlineColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return p.ctl;
            return states.contains(WidgetState.selected) ? p.ink : p.ctl;
          }),
        ),
      ),
      child: child,
    );
  }
}

// The settings slider's inner theme copies these shapes but specifies its own
// legacy colors. Resolve the page palette here without changing the player.
class _SettingsSliderTrack extends GappedSliderTrackShape {
  const _SettingsSliderTrack(this.palette);

  final AppPalette palette;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) => super.paint(
    context,
    offset,
    parentBox: parentBox,
    sliderTheme: sliderTheme.copyWith(
      activeTrackColor: palette.ink,
      inactiveTrackColor: palette.ctl,
    ),
    enableAnimation: enableAnimation,
    textDirection: textDirection,
    thumbCenter: thumbCenter,
    secondaryOffset: secondaryOffset,
    isDiscrete: isDiscrete,
    isEnabled: isEnabled,
    additionalActiveTrackHeight: additionalActiveTrackHeight,
  );
}

class _SettingsSliderThumb extends RoundSliderThumbShape {
  const _SettingsSliderThumb(this.palette)
    : super(enabledThumbRadius: 8, elevation: 0, pressedElevation: 0);

  final AppPalette palette;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) => super.paint(
    context,
    center,
    activationAnimation: activationAnimation,
    enableAnimation: enableAnimation,
    isDiscrete: isDiscrete,
    labelPainter: labelPainter,
    parentBox: parentBox,
    sliderTheme: sliderTheme.copyWith(thumbColor: palette.t1),
    textDirection: textDirection,
    value: value,
    textScaleFactor: textScaleFactor,
    sizeWithOverflow: sizeWithOverflow,
  );
}

Widget _card({required Widget child}) => CurtainSettingsCard(children: [child]);

ButtonStyle _outlinedStyle(BuildContext context) => OutlinedButton.styleFrom(
  foregroundColor: context.palette.textBody,
  side: BorderSide(color: context.palette.borderStrong),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(context.isGlass ? 18 : AppRadii.sm),
  ),
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  textStyle: Theme.of(
    context,
  ).textTheme.labelLarge?.copyWith(fontSize: AppType.label),
);

/// 主按钮（品牌底）统一样式：弹窗确认、添加配置源、选择壁纸共用。
///
/// `foregroundColor` 必须显式给 `onPrimary`：M3 下 `ElevatedButton` 的默认
/// 前景是 `colorScheme.primary`（品牌色本身），只换背景会得到「同色字压同色底」
/// 的不可见按钮（2026-10-19 实机复现后修复）。
ButtonStyle _primaryStyle(BuildContext context) => ElevatedButton.styleFrom(
  backgroundColor: context.palette.accent,
  foregroundColor: Theme.of(context).colorScheme.onPrimary,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(context.isGlass ? 18 : AppRadii.sm),
  ),
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  textStyle: Theme.of(
    context,
  ).textTheme.labelLarge?.copyWith(fontSize: AppType.label),
);

String _formatTime(int millis) {
  if (millis <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

String _errorText(Object error) {
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message;
  // 网络错误统一走配置切换的摘要（握手中断 / 无法连接 / 超时），不把 dio 的英文原文抛给用户
  if (error is DioException) return configSwitchErrorText(error);
  return error.toString().replaceFirst('Exception: ', '');
}

/// 设置项行内滑块右置时的统一宽度。
const double _kSliderWidth = 300;

Widget _sourceTextCell(
  BuildContext context,
  String text, {
  Key? key,
  String? tooltip,
  bool strong = false,
  bool current = false,
}) => Tooltip(
  message: tooltip ?? text,
  excludeFromSemantics: tooltip == null,
  child: Text(
    text,
    key: key,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: strong ? AppType.label : AppType.caption,
      fontWeight: strong ? FontWeight.w600 : FontWeight.normal,
      color: current && context.isGlass
          ? context.palette.ink
          : (strong ? context.palette.t1 : context.palette.t2),
    ),
  ),
);

class _SourceGroup extends StatelessWidget {
  const _SourceGroup({
    required this.title,
    required this.children,
    this.searchTitle,
    this.searchDescription = '',
  });
  final String title;
  final String? searchTitle;
  final String searchDescription;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (context.isGlass) {
      return GlassSettingsGroup(
        title: title,
        searchTitle: searchTitle,
        searchDescription: searchDescription,
        source: true,
        children: children,
      );
    }
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: SettingsSearchTarget(
            title: searchTitle ?? title,
            description: searchDescription,
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w600,
                  color: p.t3,
                ),
              ),
            ),
          ),
        ),
        Material(
          color: p.s1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
            side: BorderSide(color: p.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: p.line),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SourceInlineRow extends StatelessWidget {
  const _SourceInlineRow({required this.label, required this.trailing});
  final Widget label;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final inline =
          constraints.maxWidth >= 416 * SourceTableColumns.scale(context);
      final controls = Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: trailing,
      );
      return inline
          ? Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .65,
                  ),
                  child: controls,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 8), controls],
            );
    },
  );
}

class _SourceGroupNote extends StatelessWidget {
  const _SourceGroupNote(this.message, {this.action});
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Text(
      message,
      style: TextStyle(fontSize: AppType.caption, height: 1.5, color: p.t3),
    );
    return ColoredBox(
      color: context.isGlass ? Colors.transparent : p.s2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: action == null
            ? text
            : _SourceInlineRow(label: text, trailing: [action!]),
      ),
    );
  }
}

class _SourceNotice extends StatelessWidget {
  const _SourceNotice(this.message, {required this.color});
  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.palette.s1,
        border: Border.all(color: context.palette.line),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 16, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(fontSize: AppType.label, color: color),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SourceLabel extends StatelessWidget {
  const _SourceLabel({
    required this.name,
    this.description,
    this.selectAddress = false,
  });
  final String name;
  final String? description;
  final bool selectAddress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      fontSize: AppType.caption,
      height: 1.5,
      color: p.t3,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: TextStyle(
            fontSize: AppType.body,
            fontWeight: FontWeight.w600,
            color: p.t1,
          ),
        ),
        if (description case final text?)
          if (selectAddress)
            SelectableText(text, style: style)
          else
            Text(text, style: style),
      ],
    );
  }
}

class _SourceHistoryLabel extends StatelessWidget {
  const _SourceHistoryLabel({
    required this.name,
    required this.current,
    required this.note,
    required this.detail,
    required this.tooltip,
    this.detailKey,
  });
  final String name, note, detail, tooltip;
  final bool current;
  final Key? detailKey;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (current && context.isGlass) ...[
              Icon(Icons.circle, size: 6, color: p.ink),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: _sourceTextCell(context, name, strong: true, current: current),
            ),
            if (current) ...[
              const SizedBox(width: 6),
              const SourceTableBadge('当前', current: true),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Tooltip(
          message: tooltip,
          child: Text.rich(
            key: detailKey,
            TextSpan(
              style: TextStyle(
                fontSize: AppType.caption,
                color: p.t3,
                fontFeatures: AppType.numbers,
              ),
              children: [
                if (note.isNotEmpty)
                  TextSpan(
                    text: '$note · ',
                    style: TextStyle(color: p.t2),
                  ),
                TextSpan(text: detail),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _SourceUseButton extends StatelessWidget {
  const _SourceUseButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FocusOutline(
    radius: AppRadii.pill,
    child: TextButton(
      style: sourceTextActionStyle(context),
      onPressed: onPressed,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Opacity(opacity: busy ? 0 : 1, child: Text(label)),
          if (busy) const _SourceSpinner(),
        ],
      ),
    ),
  );
}

class _SourceSpinner extends StatelessWidget {
  const _SourceSpinner({this.size = 14});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: context.palette.ink,
      value: AppMotion.reduced(context) ? .65 : null,
      semanticsLabel: '正在处理',
    ),
  );
}

class _GlassHeading extends StatelessWidget {
  const _GlassHeading({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    constraints: BoxConstraints(minHeight: SettingsPane.narrow(context) ? 50 : 57),
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
    alignment: Alignment.centerLeft,
    child: child,
  );
}
