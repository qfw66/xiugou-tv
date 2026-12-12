import 'dart:convert';

/// Independent of layout profile and system brightness.
enum AppThemeSelection {
  defaultTheme('默认'),
  custom('自定义');

  const AppThemeSelection(this.label);
  final String label;

  static AppThemeSelection? tryParse(Object? value) {
    if (value == 'liquidGlass') return defaultTheme;
    for (final selection in values) {
      if (selection.name == value) return selection;
    }
    return null;
  }
}

/// Versioned, data-only theme format. Colors use #AARRGGBB (or #RRGGBB).
/// All roles are required: exporting a theme never hides derived classic colors.
class CustomThemeStyle {
  static const formatVersion = 1;
  static const maxCodeLength = 32768;
  static const paletteRoles = <String>{
    'bg',
    's1',
    's2',
    's3',
    'pop',
    'raise',
    'line',
    'lineStrong',
    'ctl',
    't1',
    't2',
    't3',
    'accent',
    'accentHover',
    'onAccent',
    'ink',
    'wash',
    'danger',
    'dangerFill',
    'onDanger',
    'success',
    'warning',
    'live',
    'scrim',
    'sourceInputSelection',
    'selectionOutline',
    'border',
    'textTitle',
    'textSub',
    'selectionInk',
    'selectionFill',
    'onSelectionInk',
    'hover',
    'pressed',
    'playerChrome',
    'playerText',
    'glassBorder',
    'sidebarBackground',
    'glassPill',
  };

  CustomThemeStyle({
    required Map<String, int> light,
    required Map<String, int> dark,
  }) : light = Map.unmodifiable(light),
       dark = Map.unmodifiable(dark) {
    for (final entry in {'light': this.light, 'dark': this.dark}.entries) {
      _object(entry.value, entry.key, paletteRoles);
      for (final color in entry.value.entries) {
        if (color.value < 0 || color.value > 0xFFFFFFFF) {
          throw FormatException('${entry.key}.${color.key}：颜色须为 32 位 ARGB');
        }
      }
    }
  }

  final Map<String, int> light;
  final Map<String, int> dark;

  static CustomThemeStyle parse(String code) {
    if (code.length > maxCodeLength) {
      throw const FormatException('样式代码不能超过 32768 个字符');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(code);
    } on FormatException catch (error) {
      final offset = error.offset ?? 0;
      final prefix = code.substring(0, offset.clamp(0, code.length).toInt());
      final line = '\n'.allMatches(prefix).length + 1;
      final column = prefix.length - prefix.lastIndexOf('\n');
      throw FormatException('JSON 第 $line 行、第 $column 列：${error.message}');
    }
    return fromJson(decoded);
  }

  static CustomThemeStyle fromJson(Object? raw) {
    final json = _object(
      raw,
      'style',
      {'version', 'light', 'dark'},
      optionalFields: {'surface'},
    );
    if (json['version'] != formatVersion || json['version'] is! int) {
      throw const FormatException('style.version：只支持版本 1');
    }
    if (json.containsKey('surface')) _validateLegacySurface(json['surface']);
    return CustomThemeStyle(
      light: _palette(json['light'], 'light'),
      dark: _palette(json['dark'], 'dark'),
    );
  }

  // Version 1 imports may contain optical metadata, never an executable effect.
  static void _validateLegacySurface(Object? raw) {
    final json = _object(raw, 'surface', {
      'glass',
      'radius',
      'opacity',
      'blur',
      'refractionWidth',
      'refractionStrength',
      'highlight',
    });
    if (json['glass'] is! bool) {
      throw const FormatException('surface.glass：须为 true 或 false');
    }
    const bounds = {
      'radius': (0.0, 48.0),
      'opacity': (.12, 1.0),
      'blur': (0.0, 30.0),
      'refractionWidth': (0.0, 48.0),
      'refractionStrength': (0.0, 1.0),
      'highlight': (0.0, 1.0),
    };
    for (final entry in bounds.entries) {
      final value = json[entry.key];
      if (value is! num ||
          !value.isFinite ||
          value < entry.value.$1 ||
          value > entry.value.$2) {
        throw FormatException(
          'surface.${entry.key}：须为 ${entry.value.$1} 至 ${entry.value.$2} 的有限数值',
        );
      }
    }
  }

  static Map<String, int> _palette(Object? raw, String path) {
    final json = _object(raw, path, paletteRoles);
    return {
      for (final role in paletteRoles) role: _color(json[role], '$path.$role'),
    };
  }

  static int _color(Object? raw, String path) {
    if (raw is! String ||
        !RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(raw)) {
      throw FormatException('$path：颜色须为 #RRGGBB 或 #AARRGGBB');
    }
    return int.parse(
      raw.length == 7 ? 'FF${raw.substring(1)}' : raw.substring(1),
      radix: 16,
    );
  }

  static String colorCode(int value) =>
      '#${value.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  Map<String, dynamic> toJson() => {
    'version': formatVersion,
    'light': {
      for (final role in paletteRoles) role: colorCode(light[role] ?? -1),
    },
    'dark': {
      for (final role in paletteRoles) role: colorCode(dark[role] ?? -1),
    },
  };

  String toCode() => const JsonEncoder.withIndent('  ').convert(toJson());

  @override
  bool operator ==(Object other) =>
      other is CustomThemeStyle && toCode() == other.toCode();
  @override
  int get hashCode => toCode().hashCode;
}

Map<String, dynamic> _object(
  Object? raw,
  String path,
  Set<String> fields, {
  Set<String> optionalFields = const {},
}) {
  if (raw is! Map) throw FormatException('$path：须为 JSON 对象');
  for (final key in raw.keys) {
    if (key is! String ||
        (!fields.contains(key) && !optionalFields.contains(key))) {
      throw FormatException('$path.$key：未知字段');
    }
  }
  for (final field in fields) {
    if (!raw.containsKey(field)) throw FormatException('$path.$field：缺少字段');
  }
  return Map<String, dynamic>.from(raw);
}
