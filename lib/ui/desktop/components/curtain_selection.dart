import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';

@immutable
class CurtainOption<T> {
  const CurtainOption({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
  });
  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;
}

/// 文本和字重不随选中状态改变，长标签及文字缩放允许自然换行。
class CurtainSegmented<T> extends StatelessWidget {
  const CurtainSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });
  final List<CurtainOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => _SelectionGroup<T>(
    options: options,
    value: value,
    onChanged: onChanged,
    tabs: false,
  );
}

class CurtainTabs<T> extends StatelessWidget {
  const CurtainTabs({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });
  final List<CurtainOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => _SelectionGroup<T>(
    options: options,
    value: value,
    onChanged: onChanged,
    tabs: true,
  );
}

class _SelectionGroup<T> extends StatelessWidget {
  const _SelectionGroup({
    required this.options,
    required this.value,
    required this.onChanged,
    required this.tabs,
  });
  final List<CurtainOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;
  final bool tabs;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final content = Wrap(
      spacing: tabs ? AppSpacing.sm : 2,
      runSpacing: AppSpacing.xs,
      children: [
        for (final option in options)
          Semantics(
            selected: option.value == value,
            child: FocusOutline(
              radius: tabs ? AppRadii.xs : AppRadii.pill,
              child: TextButton(
                onPressed: onChanged == null || !option.enabled
                    ? null
                    : () => onChanged!(option.value),
                style: ButtonStyle(
                  animationDuration: Duration.zero,
                  textStyle: WidgetStatePropertyAll(
                    Theme.of(context).textTheme.labelLarge,
                  ),
                  minimumSize: WidgetStatePropertyAll(Size(32, tabs ? 40 : 32)),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 12),
                  ),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        tabs && !context.isGlass ? AppRadii.xs : AppRadii.pill,
                      ),
                    ),
                  ),
                  side: WidgetStatePropertyAll(
                    context.isGlass && option.value == value
                        ? BorderSide(color: p.lineStrong)
                        : BorderSide.none,
                  ),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  foregroundColor: WidgetStateProperty.fromMap({
                    WidgetState.disabled: p.t3,
                    WidgetState.any: option.value == value ? p.t1 : p.t2,
                  }),
                  backgroundColor: WidgetStateProperty.fromMap({
                    WidgetState.hovered: p.s3,
                    WidgetState.pressed: p.wash,
                    WidgetState.any: (!tabs || context.isGlass) && option.value == value
                        ? (context.isGlass ? p.wash : p.raise)
                        : Colors.transparent,
                  }),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: tabs && !context.isGlass
                        ? Border(
                            bottom: BorderSide(
                              color: option.value == value
                                  ? p.ink
                                  : Colors.transparent,
                              width: 2,
                            ),
                          )
                        : null,
                  ),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: tabs ? 5 : 0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (option.icon != null) ...[
                          ExcludeSemantics(child: Icon(option.icon, size: 16)),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        Flexible(
                          child: Text(
                            option.label,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    if (context.isGlass) {
      return LiquidGlass(child: Padding(padding: const EdgeInsets.all(4), child: content));
    }
    return tabs
        ? content
        : DecoratedBox(
            decoration: BoxDecoration(
              color: p.s2,
              border: Border.all(color: p.line),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Padding(padding: const EdgeInsets.all(4), child: content),
          );
  }
}

class CurtainTab extends StatelessWidget {
  const CurtainTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      selected: selected,
      child: FocusOutline(
        radius: AppRadii.xs,
        child: TextButton(
          onPressed: onPressed,
          style: ButtonStyle(
            animationDuration: Duration.zero,
            minimumSize: const WidgetStatePropertyAll(Size(32, 40)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            foregroundColor: WidgetStateProperty.fromMap({
              WidgetState.hovered: p.t1,
              WidgetState.any: selected ? p.t1 : p.t2,
            }),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: AppType.body, fontWeight: FontWeight.w600),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              SizedBox(
                height: 40,
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  bottom: 0,
                  child: Container(
                    width: 20,
                    height: 2,
                    decoration: BoxDecoration(
                      color: p.ink,
                      borderRadius: BorderRadius.circular(AppRadii.hairline),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
