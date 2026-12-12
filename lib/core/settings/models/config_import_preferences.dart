class ConfigImportPreferences {
  const ConfigImportPreferences({this.aggregate = false});
  final bool aggregate;
  factory ConfigImportPreferences.fromJson(Object? value) {
    if (value is! Map || value['version'] != 1 || value['aggregate'] is! bool) {
      throw const FormatException('多仓导入偏好格式无效');
    }
    return ConfigImportPreferences(aggregate: value['aggregate'] as bool);
  }
  Map<String, dynamic> toJson() => {'version': 1, 'aggregate': aggregate};
}

abstract interface class ConfigImportPreferencesStorage {
  Future<ConfigImportPreferences?> readConfigImportPreferences();
  Future<void> saveConfigImportPreferences(ConfigImportPreferences value);
}
