enum OsdCorner {
  hidden('隐藏'),
  topLeft('左上'),
  topRight('右上'),
  bottomLeft('左下'),
  bottomRight('右下');

  const OsdCorner(this.label);
  final String label;
}

enum OsdField {
  title('片名与集名', OsdCorner.topLeft),
  clock('本地时间', OsdCorner.topRight),
  readSpeed('媒体读取速度'),
  resolution('解码分辨率'),
  progress('播放进度'),
  rate('播放倍速'),
  codec('视频编码'),
  fps('视频帧率');

  const OsdField(this.label, [this.initialCorner = OsdCorner.hidden]);
  final String label;
  final OsdCorner initialCorner;
}

class CornerOsdSettings {
  const CornerOsdSettings._(this.enabled, this._corners, this.fontSize);
  static const minFontSize = 10;
  static const maxFontSize = 32;
  static const defaults = CornerOsdSettings._(false, {}, 13);

  final bool enabled;
  final int fontSize;
  final Map<OsdField, OsdCorner> _corners;

  OsdCorner cornerOf(OsdField field) => _corners[field] ?? field.initialCorner;

  CornerOsdSettings withEnabled(bool enabled) =>
      CornerOsdSettings._(enabled, _corners, fontSize);

  CornerOsdSettings withFontSize(int size) => CornerOsdSettings._(
    enabled,
    _corners,
    size.clamp(minFontSize, maxFontSize).toInt(),
  );

  CornerOsdSettings withCorner(OsdField field, OsdCorner corner) =>
      CornerOsdSettings._(enabled, {..._corners, field: corner}, fontSize);

  factory CornerOsdSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final corners = raw['corners'];
    final size = raw['fontSize'];
    return CornerOsdSettings._(raw['enabled'] == true, {
      if (corners is Map)
        for (final field in OsdField.values)
          for (final corner in OsdCorner.values)
            if (corners[field.name] == corner.name) field: corner,
    }, size is num && size.isFinite
        ? size.clamp(minFontSize, maxFontSize).round()
        : defaults.fontSize);
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'fontSize': fontSize,
    'corners': {
      for (final field in OsdField.values) field.name: cornerOf(field).name,
    },
  };

  @override
  bool operator ==(Object other) =>
      other is CornerOsdSettings &&
      enabled == other.enabled &&
      fontSize == other.fontSize &&
      OsdField.values.every(
        (field) => cornerOf(field) == other.cornerOf(field),
      );

  @override
  int get hashCode =>
      Object.hash(enabled, fontSize, Object.hashAll(OsdField.values.map(cornerOf)));
}
