class MdblistPreferences {
  const MdblistPreferences({this.ratingsEnabled = true});

  final bool ratingsEnabled;

  factory MdblistPreferences.fromJson(Object? value) {
    if (value == null) return const MdblistPreferences();
    if (value is! Map) throw const FormatException('MDBList 设置格式无效');
    final enabled = value['ratingsEnabled'] ?? true;
    if (enabled is! bool) throw const FormatException('MDBList 设置格式无效');
    return MdblistPreferences(ratingsEnabled: enabled);
  }

  Map<String, Object> toJson() => {'ratingsEnabled': ratingsEnabled};

  @override
  bool operator ==(Object other) =>
      other is MdblistPreferences && other.ratingsEnabled == ratingsEnabled;

  @override
  int get hashCode => ratingsEnabled.hashCode;

  @override
  String toString() => 'MdblistPreferences(ratingsEnabled: $ratingsEnabled)';
}
