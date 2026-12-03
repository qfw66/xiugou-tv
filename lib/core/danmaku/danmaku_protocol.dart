/// 自定义弹幕接口的协议方言。
///
/// 内置接口固定是 [fongmi]（维护者自部署的 LogVar Danmu API）；自定义接口由用户填写，
/// 常见两种部署形态，路径完全不同：
///
/// - [fongmi]：`GET <base>/danmaku?name=&episode=` 拿候选，候选地址是 `<base>/comment/<id>`；
/// - [dandanplay]：弹弹play V2「站点协议」，`GET <base>/api/v2/search?keyword=` →
///   `GET <base>/api/v2/bangumi/<animeId>` → `GET <base>/api/v2/comment/<episodeId>`。
///
/// 两种协议的弹幕正文格式相同（`{"comments":[{"p":"秒,模式,颜色…","m":"文本"}]}`），
/// 只有「怎么找到这一集」不同，见 `danmaku_api.dart`。
///
/// 默认 [auto]：先按 [fongmi] 请求，服务端不认（非 2xx）再按 [dandanplay] 重试，
/// 用户把地址粘上就能用，不需要知道自己部署的是哪种。
enum DanmakuProtocol {
  auto('auto', '自动识别'),
  fongmi('fongmi', 'FongMi /danmaku'),
  dandanplay('dandanplay', '弹弹play V2');

  const DanmakuProtocol(this.id, this.label);

  final String id;
  final String label;

  static DanmakuProtocol fromJson(Object? value) =>
      values.firstWhere((protocol) => protocol.id == value, orElse: () => auto);
}
