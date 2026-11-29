import 'package:flutter/material.dart';

import 'desktop_gif_loading.dart';

class DesktopConfigLoading extends StatelessWidget {
  const DesktopConfigLoading({super.key, required this.label});

  static const asset = DesktopGifLoading.firstAsset;
  final String label;

  @override
  Widget build(BuildContext context) => DesktopGifLoading(label: label);
}
