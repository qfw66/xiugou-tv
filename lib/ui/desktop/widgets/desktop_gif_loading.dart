import 'dart:math';

import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

class DesktopGifLoading extends StatefulWidget {
  const DesktopGifLoading({super.key, required this.label});

  static const firstAsset = 'assets/config_loading/load01.gif';
  final String label;

  @override
  State<DesktopGifLoading> createState() => _DesktopGifLoadingState();
}

class _DesktopGifLoadingState extends State<DesktopGifLoading> {
  static const _assets = [
    DesktopGifLoading.firstAsset,
    'assets/config_loading/load02.gif',
  ];
  static final _random = Random();
  final _asset = _assets[_random.nextInt(_assets.length)];

  @override
  Widget build(BuildContext context) {
    final color = context.palette.t2;
    final still = Icon(Icons.hourglass_empty_rounded, color: color);
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 96,
            child: AppMotion.reduced(context)
                ? still
                : Image.asset(
                    _asset,
                    fit: BoxFit.contain,
                    cacheWidth: 192,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => still,
                  ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            widget.label,
            textAlign: TextAlign.center,
            style: TextStyle(color: color),
          ),
        ],
      ),
    );
  }
}
