/// 弹幕路由偏好。私有地址由构建配置提供，不写入用户设置。
enum DanmakuSource {
  automatic('auto', '自动选择'),
  primary('primary', '默认接口'),
  secondary('overide', '备用接口（Overide）'),
  backupTwo('backup2', '备用接口 2'),
  backupThree('backup3', '备用接口 3'),
  backupFour('backup4', '备用接口 4');

  const DanmakuSource(this.id, this.label);

  final String id;
  final String label;

  static DanmakuSource fromJson(Object? value) =>
      values.firstWhere((source) => source.id == value, orElse: () => automatic);
}
