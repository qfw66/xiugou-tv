part of 'settings_page.dart';

/// 播放器与解码设置：分别展示保存状态与播放器参数确认结果
class PlayerSettingsPanel extends StatefulWidget {
  final SettingsRepository settingsRepository;

  final PlayerSettingsApplication? application;

  /// §43 是否显示「弹幕」分组（null = 总是显示）
  ///
  /// 以前只有内置接口可用，所以未配置就整组隐藏；现在用户可以在分组里自己填
  /// 「自定义接口」地址，分组必须能看到，否则源码构建根本没法开启弹幕。
  final bool? danmakuAvailable;

  /// 第三方播放器程序选择器；缺省使用系统 .exe 文件选择框。
  final Future<String?> Function()? pickExternalPlayerExecutable;

  const PlayerSettingsPanel({
    super.key,
    required this.settingsRepository,
    this.application,
    this.danmakuAvailable,
    this.pickExternalPlayerExecutable,
  });

  static const List<double> rateOptions = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  @override
  State<PlayerSettingsPanel> createState() => _PlayerSettingsPanelState();
}

class _PlayerSettingsPanelState extends State<PlayerSettingsPanel> {
  static const List<double> rateOptions = PlayerSettingsPanel.rateOptions;

  SettingsRepository get settingsRepository => widget.settingsRepository;
  late final Stream<PlayerSettings> _stream =
      settingsRepository.playerSettingsStream;

  /// 片头片尾偏好：本面板持有一条订阅（避免 StreamBuilder 在懒加载列表中重复监听同一流）
  PlaySkipPreferences _playSkip = const PlaySkipPreferences();
  bool _playSkipReadFailed = false;
  StreamSubscription<PlaySkipPreferences>? _playSkipSubscription;

  @override
  void initState() {
    super.initState();
    _playSkip = settingsRepository.playSkipPreferences;
    _playSkipReadFailed = settingsRepository.playSkipReadFailed;
    _playSkipSubscription = settingsRepository.playSkipPreferencesStream.listen(
      (next) {
        if (!mounted) return;
        setState(() {
          _playSkip = next;
          _playSkipReadFailed = settingsRepository.playSkipReadFailed;
        });
      },
    );
  }

  @override
  void dispose() {
    unawaited(_playSkipSubscription?.cancel());
    super.dispose();
  }

  void _update(PlayerSettings next) {
    unawaited(_saveWithStatus(settingsRepository.updatePlayerSettings(next)));
  }

  void _updateCornerOsd(CornerOsdSettings Function(CornerOsdSettings) change) {
    final settings = settingsRepository.playerSettings;
    _update(settings.copyWith(cornerOsd: change(settings.cornerOsd)));
  }

  /// 弹幕「恢复默认」的目标值：外观 / 屏蔽 / 速度回默认，自定义接口与字体文件路径保留
  /// （两者都是用户提供的资源，清掉会直接弄丢可用配置）。
  static DanmakuSettings _danmakuDefaultsFor(DanmakuSettings current) =>
      DanmakuSettings.defaults.copyWith(
        customApiUrl: current.customApiUrl,
        fontFamilyPath: current.fontFamilyPath,
        blocklist: current.blocklist,
      );

  void _updatePlaySkip(PlaySkipPreferences next) {
    unawaited(_saveWithStatus(settingsRepository.updatePlaySkipPreferences(next)));
  }

  Future<void> _openIntroDb() async {
    const url = 'https://theintrodb.org/';
    if (!await _AboutPanelState._defaultOpen(url) && mounted) {
      showAppMessage('无法打开：$url', type: AppMessageType.error);
    }
  }

  Widget _introDbRow(BuildContext context) {
    final p = context.palette;
    const categories = PlaySkipPreferences.introDbCategories;
    final auto = _playSkip.introDbAuto;
    return SettingsRow(
      title: 'TheIntroDB 在线片段',
      description: '点播时匿名查询影片公开编号、季集号与时长（无痕模式不查询）。\n'
          '默认仅提示，选中类型将自动跳过；跳过片尾可能错过彩蛋。',
      searchLabels: [for (final category in categories) category.label],
      trailing: Switch.adaptive(
        key: const ValueKey('setting-introdb'),
        value: _playSkip.introDbEnabled,
        onChanged: _playSkipReadFailed
            ? null
            : (value) => unawaited(_saveWithStatus(settingsRepository.updateIntroDb(value))),
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSize(
            duration: AppMotion.durationOf(context, AppMotion.fast),
            curve: AppMotion.ease,
            alignment: Alignment.topLeft,
            child: !_playSkip.introDbEnabled
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: [
                        for (final category in categories)
                          Builder(builder: (context) {
                            final selected = auto.contains(category);
                            return FilterChip(
                              key: ValueKey('setting-introdb-auto-${category.key}'),
                              label: Text(
                                category.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              selected: selected,
                              visualDensity: VisualDensity.compact,
                              shape: const StadiumBorder(),
                              side: BorderSide(
                                color: selected ? p.selectionOutline : p.line,
                              ),
                              backgroundColor: p.s1,
                              selectedColor: p.wash,
                              checkmarkColor: p.ink,
                              labelStyle: TextStyle(
                                fontSize: AppType.caption,
                                color: selected ? p.ink : p.t2,
                              ),
                              onSelected: _playSkipReadFailed
                                  ? null
                                  : (value) => unawaited(_saveWithStatus(
                                      settingsRepository.updateIntroDb(
                                        value,
                                        category: category.key,
                                      ),
                                    )),
                            );
                          }),
                      ],
                    ),
                  ),
          ),
          TextButton.icon(
            onPressed: _openIntroDb,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.xs,
              ),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: p.t2,
              textStyle: const TextStyle(fontSize: AppType.caption),
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('来源：TheIntroDB 官网'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerSettings>(
      stream: _stream,
      initialData: settingsRepository.playerSettings,
      builder: (context, snapshot) {
        final s = snapshot.data ?? settingsRepository.playerSettings;
        final preloadOptionsEnabled =
            s.autoPlayNextEpisode && s.preloadNextEpisode;
        final danmakuSources = configuredDanmakuSources(
          customBase: s.danmaku.customApiUrl,
        );
        return _PanelScaffold(
          title: '播放器与解码',
          subtitle: '修改后自动保存；即时参数的播放器确认结果见下方，保存与应用相互独立',
          actions: [
            CurtainButton(
              onPressed: s == PlayerSettings.defaults
                  ? null
                  : () => unawaited(
                      _saveWithStatus(settingsRepository.resetPlayerSettings()),
                    ),
              icon: Icons.restart_alt_rounded,
              label: '恢复默认',
              variant: CurtainButtonVariant.secondary,
            ),
          ],
          children: [
            _PlayerApplicationStatus(application: widget.application),
            SettingsGroup(
              title: '解码',
              children: [
                SettingsRow(
                  title: '解码方式',
                  description: '自动模式优先硬解并在失败时回退软解；画面异常或黑屏时可改用「拷回模式」或软件解码',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-hwdec'),
                    options: PlayerSettings.hwdecOptions,
                    value: s.hwdec,
                    onChanged: (v) => _update(s.copyWith(hwdec: v)),
                  ),
                ),
                SettingsRow(
                  title: '网络缓冲时长',
                  description: '预读的最大秒数；网络不稳定时适当调大',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-cache'),
                    value: s.cacheSecs.toDouble(),
                    min: PlayerSettings.minCacheSecs.toDouble(),
                    max: PlayerSettings.maxCacheSecs.toDouble(),
                    divisions:
                        (PlayerSettings.maxCacheSecs -
                            PlayerSettings.minCacheSecs) ~/
                        5,
                    format: (v) => '${v.round()} 秒',
                    onCommit: (v) => _update(s.copyWith(cacheSecs: v.round())),
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: '音频',
              children: [
                SettingsRow(
                  title: '声道输出',
                  description: '双声道混音适合耳机与普通音箱；5.1 / 7.1 需要对应的音响设备',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-audio-channels'),
                    options: PlayerSettings.audioChannelOptions,
                    value: s.audioChannels,
                    onChanged: (v) => _update(s.copyWith(audioChannels: v)),
                  ),
                ),
                SettingsRow(
                  title: '音画同步偏置',
                  description: '正值让声音延后，负值让声音提前',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-audio-delay'),
                    value: s.audioDelayMs.toDouble(),
                    min: PlayerSettings.minAudioDelayMs.toDouble(),
                    max: PlayerSettings.maxAudioDelayMs.toDouble(),
                    divisions:
                        (PlayerSettings.maxAudioDelayMs -
                            PlayerSettings.minAudioDelayMs) ~/
                        100,
                    format: (v) =>
                        '${v >= 0 ? '+' : ''}${(v / 1000).toStringAsFixed(1)} 秒',
                    onCommit: (v) =>
                        _update(s.copyWith(audioDelayMs: v.round())),
                  ),
                ),
                SettingsRow(
                  title: '默认音量',
                  description: '下次启动时的初始音量',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-volume'),
                    value: s.defaultVolume,
                    min: 0,
                    max: 100,
                    divisions: 20,
                    format: (v) => '${v.round()}%',
                    onCommit: (v) =>
                        _update(s.copyWith(defaultVolume: v.roundToDouble())),
                  ),
                ),
                SettingsRow(
                  title: '最大音量上限',
                  description: '开启软件音量增益（150% / 200%）以放大偏小片源；过高可能引入削波失真',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-max-volume'),
                    options: const [
                      PlayerOption('100', '100%（默认）'),
                      PlayerOption('150', '150%（软件增益）'),
                      PlayerOption('200', '200%（强力增益）'),
                    ],
                    value: '${s.maxVolume}',
                    onChanged: (v) =>
                        _update(s.copyWith(maxVolume: int.tryParse(v) ?? 100)),
                  ),
                ),
                SettingsRow(
                  title: '音频增强',
                  description: '夜间模式经 dynaudnorm 压缩大动态避免爆音；人声增强突出电影对白',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-audio-enhance'),
                    options: [
                      for (final mode in AudioEnhanceMode.values)
                        PlayerOption(mode.name, mode.label),
                    ],
                    value: s.audioEnhanceMode.name,
                    onChanged: (v) => _update(
                      s.copyWith(audioEnhanceMode: AudioEnhanceMode.parse(v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '默认倍速',
                  description: '每次起播时的播放倍速（直播固定 1x）',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-rate'),
                    options: [
                      for (final r in rateOptions) PlayerOption('$r', '${r}x'),
                    ],
                    value:
                        '${rateOptions.contains(s.defaultRate) ? s.defaultRate : 1.0}',
                    onChanged: (v) =>
                        _update(s.copyWith(defaultRate: double.parse(v))),
                  ),
                ),
                SettingsRow(
                  title: '记住播放倍速',
                  description: '开启后，在播放器中手动调整倍速会自动保存为默认倍速（长按临时加速与直播不写入）',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-remember-playback-rate'),
                    value: s.rememberPlaybackRate,
                    onChanged: (value) =>
                        _update(s.copyWith(rememberPlaybackRate: value)),
                  ),
                ),
                SettingsRow(
                  title: '长按倍速倍率',
                  description:
                      '播放页按住 ${s.shortcuts.primarySeekForward.label} 超过 0.4 秒临时加速，松开恢复原倍速；'
                      '短按仍是快进 10 秒，直播不生效',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-hold-rate'),
                    options: [
                      for (final r in PlayerSettings.holdRateOptions)
                        PlayerOption(
                          '$r',
                          '${r.toInt()}x${r == PlayerSettings.defaultHoldRate ? '（默认）' : ''}',
                        ),
                    ],
                    value: '${s.holdRate}',
                    onChanged: (v) =>
                        _update(s.copyWith(holdRate: double.parse(v))),
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: '字幕样式',
              children: [
                SettingsRow(
                  title: '字幕垂直位置',
                  description: '100% 贴近画面底边，调小数值将字幕整体上移（mpv sub-pos）',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-sub-pos'),
                    value: s.subtitleStyle.subPos.toDouble(),
                    min: SubtitleStyleSettings.minSubPos.toDouble(),
                    max: SubtitleStyleSettings.maxSubPos.toDouble(),
                    divisions:
                        SubtitleStyleSettings.maxSubPos -
                        SubtitleStyleSettings.minSubPos,
                    format: (v) => '${v.round()}%',
                    onCommit: (v) => _update(
                      s.copyWith(
                        subtitleStyle: s.subtitleStyle.copyWith(
                          subPos: v.round(),
                        ),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '字幕颜色',
                  description: '应用于软字幕（SRT / VTT / 未指定样式的 ASS）的默认文字颜色',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-sub-color'),
                    options: SubtitleStyleSettings.colorOptions,
                    value: s.subtitleStyle.subColor,
                    onChanged: (v) => _update(
                      s.copyWith(
                        subtitleStyle: s.subtitleStyle.copyWith(subColor: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '字幕描边粗细',
                  description: '调整文字外描边宽度（0 ~ 6），改善浅色画面下的字幕可读性',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-sub-border-size'),
                    value: s.subtitleStyle.subBorderSize,
                    min: SubtitleStyleSettings.minBorderSize,
                    max: SubtitleStyleSettings.maxBorderSize,
                    divisions: 12,
                    format: (v) => v.toStringAsFixed(1),
                    onCommit: (v) => _update(
                      s.copyWith(
                        subtitleStyle: s.subtitleStyle.copyWith(
                          subBorderSize: double.parse(v.toStringAsFixed(1)),
                        ),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '字幕粗体',
                  description: '加粗软字幕文字，提升大屏或高分屏观感',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-sub-bold'),
                    value: s.subtitleStyle.subBold,
                    onChanged: (v) => _update(
                      s.copyWith(
                        subtitleStyle: s.subtitleStyle.copyWith(subBold: v),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: '屏显',
              children: [
                SettingsRow(
                  title: '四角屏显',
                  description: '在播放画面的四角常驻显示所选信息，关闭后保留布局',
                  searchLabels: const ['OSD', '网速', '时间', '帧率', '屏显字号', '字体大小'],
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-corner-osd'),
                    value: s.cornerOsd.enabled,
                    onChanged: (value) =>
                        _updateCornerOsd((osd) => osd.withEnabled(value)),
                  ),
                ),
                if (s.cornerOsd.enabled) ...[
                  SettingsRow(
                    title: '屏显字号',
                    trailing: _SliderControl(
                      key: const ValueKey('setting-osd-size'),
                      value: s.cornerOsd.fontSize.toDouble(),
                      min: CornerOsdSettings.minFontSize.toDouble(),
                      max: CornerOsdSettings.maxFontSize.toDouble(),
                      divisions: CornerOsdSettings.maxFontSize -
                          CornerOsdSettings.minFontSize,
                      semanticLabel: '屏显字号',
                      format: (v) => '${v.round()}',
                      onCommit: (v) => _updateCornerOsd(
                        (osd) => osd.withFontSize(v.round()),
                      ),
                    ),
                  ),
                  for (final field in OsdField.values)
                    SettingsRow(
                      title: field.label,
                      searchLabels: const ['四角屏显'],
                      trailing: _OptionDropdown(
                        key: ValueKey('setting-corner-osd-${field.name}'),
                        options: [
                          for (final corner in OsdCorner.values)
                            PlayerOption(corner.name, corner.label),
                        ],
                        value: s.cornerOsd.cornerOf(field).name,
                        onChanged: (value) => _updateCornerOsd((osd) =>
                            osd.withCorner(field, OsdCorner.values.byName(value))),
                      ),
                    ),
                ],
              ],
            ),
            SettingsGroup(
              title: '播放页',
              children: [
                SettingsRow(
                  title: '独立播放窗口',
                  description: '在单独窗口播放，主窗口可继续浏览；从下一次主动打开播放生效',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-independent-playback-window'),
                    value: s.independentPlaybackWindow,
                    onChanged: (value) =>
                        _update(s.copyWith(independentPlaybackWindow: value)),
                  ),
                ),
                SettingsRow(
                  title: '允许多个独立播放窗口',
                  description: '不同影片可同时播放，再次打开同一影片会回到已有窗口',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-multiple-playback-windows'),
                    value: s.multiplePlaybackWindows,
                    onChanged: s.independentPlaybackWindow
                        ? (value) => _update(s.copyWith(multiplePlaybackWindows: value))
                        : null,
                  ),
                ),
                SettingsRow(
                  title: '开始播放时自动全屏',
                  description: '首次进入播放状态时自动全屏；手动退出全屏后本次播放不再重复触发',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-auto-fullscreen-on-play'),
                    value: s.autoFullScreenOnPlay,
                    onChanged: (value) =>
                        _update(s.copyWith(autoFullScreenOnPlay: value)),
                  ),
                ),
                SettingsRow(
                  title: '后台播放',
                  description: '默认关闭：窗口最小化或隐藏到托盘时自动暂停，恢复窗口后自动续播；返回退出播放页始终停止播放',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-background-playback'),
                    value: s.backgroundPlayback,
                    onChanged: (value) =>
                        _update(s.copyWith(backgroundPlayback: value)),
                  ),
                ),
                SettingsRow(
                  title: '自动画中画',
                  description: '播放中且无弹窗遮挡时自动切入置顶小窗；开启「最小化时」将优先于最小化暂停/隐藏托盘',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-auto-pip-mode'),
                    options: [
                      for (final mode in AutoPipMode.values)
                        PlayerOption(mode.name, mode.label),
                    ],
                    value: s.autoPipMode.name,
                    onChanged: (v) =>
                        _update(s.copyWith(autoPipMode: AutoPipMode.parse(v))),
                  ),
                ),
                SettingsRow(
                  title: '播放时隐藏标题栏',
                  description:
                      '开启后播放页顶到窗口上沿（无边框观感）；'
                      '鼠标移到窗口顶部会临时滑出标题栏，可用于拖动 / 最小化 / 关闭',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-hide-window-title-bar'),
                    value: s.hideWindowTitleBar,
                    onChanged: (value) =>
                        _update(s.copyWith(hideWindowTitleBar: value)),
                  ),
                ),
                SettingsRow(
                  title: '底部细进度条',
                  description:
                      '控制条收起后，在画面最下方显示一条细进度线；'
                      '关闭后画面底部保持干净',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-show-mini-progress'),
                    value: s.showMiniProgress,
                    onChanged: (value) =>
                        _update(s.copyWith(showMiniProgress: value)),
                  ),
                ),
                SettingsRow(
                  title: '显示片名标识',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-show-playback-title-logo'),
                    value: s.showPlaybackTitleLogo,
                    onChanged: (value) =>
                        _update(s.copyWith(showPlaybackTitleLogo: value)),
                  ),
                ),
                SettingsRow(
                  title: '显示视频分辨率',
                  description: '在播放器左上角显示实际视频宽高；默认关闭，播放中即时生效',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-show-resolution'),
                    value: s.showResolution,
                    onChanged: (value) =>
                        _update(s.copyWith(showResolution: value)),
                  ),
                ),
                SettingsRow(
                  title: '播放时自动隐藏鼠标',
                  description:
                      '播放中鼠标静止 5 秒后隐藏光标，一动立即出现；'
                      '关闭后光标始终可见',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-auto-hide-cursor'),
                    value: s.autoHideCursor,
                    onChanged: (value) =>
                        _update(s.copyWith(autoHideCursor: value)),
                  ),
                ),
                SettingsRow(
                  title: '播放时补浏览器请求头',
                  description:
                      '站点没给 UA/Referer 时补浏览器默认值；'
                      '有些源按 UA 拦截非浏览器请求（清单读一半就断）可开启。'
                      '个别源若反而播不了，关掉即可回到原始请求头',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-browser-headers'),
                    value: s.browserHeaders,
                    onChanged: (value) =>
                        _update(s.copyWith(browserHeaders: value)),
                  ),
                ),
                SettingsRow(
                  title: '直链自动识别播放方式',
                  description:
                      '播放直链时先只读清单（最多 4 秒）判定点播 / 直播：'
                      '识别为点播就启用进度条并按点播参数播放。'
                      '识别失败按直播播放；播放中可在直播页左上角「播放方式」改成「按点播 / 按直播」',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-auto-detect-direct-mode'),
                    value: s.autoDetectLiveDirectMode,
                    onChanged: (value) =>
                        _update(s.copyWith(autoDetectLiveDirectMode: value)),
                  ),
                ),
                MergeSemantics(
                  child: SettingsRow(
                    title: '自动播放下一集',
                    description: '点播剧集',
                    trailing: Switch.adaptive(
                      key: const ValueKey('setting-auto-play-next-episode'),
                      value: s.autoPlayNextEpisode,
                      onChanged: (value) =>
                          _update(s.copyWith(autoPlayNextEpisode: value)),
                    ),
                  ),
                ),
                MergeSemantics(
                  child: SettingsRow(
                    title: '预加载下一集',
                    description: s.autoPlayNextEpisode ? '' : '自动播放下一集已关闭',
                    trailing: Switch.adaptive(
                      key: const ValueKey('setting-preload-next-episode'),
                      value: s.preloadNextEpisode,
                      onChanged: s.autoPlayNextEpisode
                          ? (value) => _update(
                              settingsRepository.playerSettings.copyWith(
                                preloadNextEpisode: value,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
                SettingsRow(
                  title: '预加载触发进度',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-next-episode-preload-progress'),
                    semanticLabel: '预加载触发进度',
                    value: s.nextEpisodePreloadProgressPercent.toDouble(),
                    min: PlayerSettings.minNextEpisodePreloadProgressPercent
                        .toDouble(),
                    max: PlayerSettings.maxNextEpisodePreloadProgressPercent
                        .toDouble(),
                    divisions:
                        PlayerSettings.maxNextEpisodePreloadProgressPercent -
                        PlayerSettings.minNextEpisodePreloadProgressPercent,
                    format: (v) => '${v.round()}%',
                    onCommit: preloadOptionsEnabled
                        ? (v) => _update(
                            settingsRepository.playerSettings.copyWith(
                              nextEpisodePreloadProgressPercent: v.round(),
                            ),
                          )
                        : null,
                  ),
                ),
                SettingsRow(
                  title: '预加载缓冲上限',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-next-episode-preload-buffer'),
                    semanticLabel: '预加载缓冲上限',
                    value: s.nextEpisodePreloadBufferMiB.toDouble(),
                    min: PlayerSettings.minNextEpisodePreloadBufferMiB.toDouble(),
                    max: PlayerSettings.maxNextEpisodePreloadBufferMiB.toDouble(),
                    divisions:
                        PlayerSettings.maxNextEpisodePreloadBufferMiB -
                        PlayerSettings.minNextEpisodePreloadBufferMiB,
                    format: (v) => '${v.round()} MiB',
                    onCommit: preloadOptionsEnabled
                        ? (v) => _update(
                            settingsRepository.playerSettings.copyWith(
                              nextEpisodePreloadBufferMiB: v.round(),
                            ),
                          )
                        : null,
                  ),
                ),
                MergeSemantics(
                  child: SettingsRow(
                    title: '资源失效自动搜索',
                    description:
                        '站源返回空详情或资源已失效时，自动按片名跳转搜索；'
                        '关闭后保留当前页面，仍可手动搜索，不影响自动换线路',
                    trailing: Switch.adaptive(
                      key: const ValueKey(
                        'setting-auto-search-on-resource-failure',
                      ),
                      value: s.autoSearchOnResourceFailure,
                      onChanged: (value) => _update(
                        s.copyWith(autoSearchOnResourceFailure: value),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '自动换线路',
                  description:
                      '起播早期出错时自动尝试同一集的其他线路；'
                      '关闭后只提示错误，可在播放器「选集 / 线路」抽屉里手动换',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-auto-line-switch'),
                    value: s.autoLineSwitch,
                    onChanged: (value) =>
                        _update(s.copyWith(autoLineSwitch: value)),
                  ),
                ),
                SettingsRow(
                  title: '同站线路耗尽后自动换站',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-auto-cross-site-switch'),
                    value: s.autoLineSwitch && s.autoCrossSiteSwitch,
                    onChanged: s.autoLineSwitch
                        ? (value) =>
                              _update(s.copyWith(autoCrossSiteSwitch: value))
                        : null,
                  ),
                ),
              ],
            ),
            // §43 弹幕设置总是可见：用户可以在「自定义接口」里填自己的服务地址；
            // 播放页的弹幕按钮 / D 键仍以「内置接口或自定义接口任一可用」为前提。
            if (widget.danmakuAvailable ?? true) ...[
              SettingsGroup(
                title: '弹幕',
                action: CurtainButton(
                  key: const ValueKey('setting-danmaku-reset'),
                  onPressed: s.danmaku == _danmakuDefaultsFor(s.danmaku)
                      ? null
                      : () => _update(
                          s.copyWith(
                            danmaku: _danmakuDefaultsFor(s.danmaku),
                          ),
                        ),
                  label: '恢复弹幕默认设置',
                  variant: CurtainButtonVariant.text,
                  size: CurtainButtonSize.small,
                ),
                children: [
                  _DanmakuCustomApiRow(
                    value: s.danmaku.customApiUrl,
                    onCommit: (url) => _update(
                      s.copyWith(
                        danmaku: s.danmaku.copyWith(customApiUrl: url),
                      ),
                    ),
                  ),
                  SettingsRow(
                    title: '接口协议',
                    description: '自定义接口的协议方言：默认「自动识别」，FongMi `/danmaku` 不通就换弹弹play V2；'
                        '知道自己部署的是哪种时可以手动指定。内置接口不受影响',
                    trailing: SettingsSelect<DanmakuProtocol>(
                      controlKey:
                          const ValueKey('setting-danmaku-custom-protocol'),
                      label: '接口协议',
                      width: 180,
                      value: s.danmaku.customApiProtocol,
                      options: {
                        for (final protocol in DanmakuProtocol.values)
                          protocol: protocol.label,
                      },
                      onChanged: (protocol) => _update(
                        s.copyWith(
                          danmaku: s.danmaku.copyWith(
                            customApiProtocol: protocol,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (danmakuSources.length > 1)
                    SettingsRow(
                      title: '弹幕接口',
                      description: '手动选择自动匹配与搜索使用的接口；与播放弹窗同步，切换后重新匹配当前集',
                      trailing: SettingsSelect<DanmakuSource>(
                        controlKey: const ValueKey('setting-danmaku-source'),
                        label: '弹幕接口',
                        width: 210,
                        value: danmakuSources.contains(s.danmaku.source)
                            ? s.danmaku.source
                            : DanmakuSource.automatic,
                        options: {
                          DanmakuSource.automatic: DanmakuSource.automatic.label,
                          for (final source in danmakuSources) source: source.label,
                        },
                        onChanged: (source) {
                          final current = settingsRepository.playerSettings;
                          _update(current.copyWith(
                            danmaku: current.danmaku.copyWith(source: source),
                          ));
                        },
                      ),
                    ),
                  SettingsRow(
                    title: '播放时显示弹幕',
                    description:
                        '点播起播时自动匹配并显示弹幕（直播不显示）；'
                        '播放中可用控制条「弹幕」按钮或 D 键临时开关，不影响这里的默认值',
                    trailing: Switch.adaptive(
                      key: const ValueKey('setting-danmaku-enabled'),
                      value: s.danmakuEnabled,
                      onChanged: (value) =>
                          _update(s.copyWith(danmakuEnabled: value)),
                    ),
                  ),
                  SettingsRow(
                    title: '个人屏蔽词', description: '在本机隐藏包含指定文字的点播和直播弹幕',
                    trailing: TextButton(onPressed: () => showDanmakuBlocklist(context, settingsRepository),
                      child: const Text('管理屏蔽词')),
                  ),
                  _DanmakuSettingsRows(
                    value: s.danmaku,
                    onChanged: (d) => _update(s.copyWith(danmaku: d)),
                  ),
                ],
              ),
            ],
            SettingsGroup(
              title: '第三方播放器',
              note: const Text(
                '在播放页打开第三方播放器，启动成功后暂停内置播放器。'
                '外部播放进度不会回传；使用本地代理地址时，请保持本应用运行。',
              ),
              children: [
                _ExternalPlayerSettingsCard(
                  value: s.externalPlayer,
                  pickExecutable: widget.pickExternalPlayerExecutable,
                  onChanged: (value) => _update(
                    settingsRepository.playerSettings.copyWith(
                      externalPlayer: value,
                    ),
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: 'HLS 广告',
              children: [
                SettingsRow(
                  title: '广告区间分析',
                  description: '从点播清单识别有明确边界的广告。在播放面板的「跳过」页可手动分析、跳过或撤销。',
                  trailing: SettingsSelect<HlsAdMode>(
                    controlKey: const ValueKey('setting-hls-ad-mode'),
                    label: '广告区间分析',
                    value: s.hlsAdMode,
                    options: {for (final mode in HlsAdMode.values) mode: mode.label},
                    onChanged: (mode) => _update(settingsRepository.playerSettings.copyWith(hlsAdMode: mode)),
                  ),
                ),
                SettingsRow(
                  title: '显示广告识别时间轴',
                  description: '控制时间轴上的广告标记显示，广告识别与跳过仍遵循所选模式。',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-hls-ad-timeline'),
                    value: s.showHlsAdTimeline,
                    onChanged: (value) => _update(
                      settingsRepository.playerSettings.copyWith(
                        showHlsAdTimeline: value,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: '片头片尾',
              children: [
                SettingsRow(
                  title: '片头片尾跳过',
                  description: _playSkipReadFailed
                      ? '片头片尾偏好读取失败，修复文件后可重新读取'
                      : s.autoPlayNextEpisode
                      ? '开启后：起播跳过片头，到达片尾点自动进入下一集（按影片记忆、跨集共享；播放器内可设置时间点）'
                      : '自动播放下一集已关闭，仅跳过片头',
                  descriptionColor: _playSkipReadFailed
                      ? context.palette.warning
                      : null,
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-play-skip'),
                    value: _playSkip.enabled,
                    onChanged: _playSkipReadFailed
                        ? null
                        : (value) => _updatePlaySkip(
                            settingsRepository.playSkipPreferences.copyWith(
                              enabled: value,
                            ),
                          ),
                  ),
                  footer: _playSkipReadFailed
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => unawaited(
                              _saveWithStatus(
                                settingsRepository.reloadPlaySkipPreferences(),
                              ),
                            ),
                            child: const Text('重新读取片头片尾偏好'),
                          ),
                        )
                      : null,
                ),
                _introDbRow(context),
              ],
            ),
            SettingsGroup(
              title: '超分与画质增强',
              children: [
                SettingsRow(
                  title: '实拍超分 / 锐化预设',
                  description:
                      '基于兼容 ANGLE GLES 2.0 与 macOS OpenGL 的 Fragment GLSL 着色器，'
                      '适合电影与剧集实拍画面（与 Anime4K 独立，2× 预设会自动拉升输出渲染分辨率）',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-super-resolution'),
                    options: [
                      for (final preset in SuperResolutionPreset.values)
                        PlayerOption(preset.name, preset.label),
                    ],
                    value: s.videoEnhancement.superResolution.name,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement: s.videoEnhancement.copyWith(
                          superResolution: SuperResolutionPreset.parse(v),
                        ),
                      ),
                    ),
                  ),
                ),
                if (s.videoEnhancement.superResolution ==
                    SuperResolutionPreset.custom)
                  SettingsRow(
                    title: '自定义 GLSL 着色器',
                    description: s.videoEnhancement.customShaderPaths.isEmpty
                        ? '支持导入本地兼容 mpv Fragment GLSL 的 .glsl / .hook 文件（不支持 //!COMPUTE 计算着色器）'
                        : '已加载 ${s.videoEnhancement.customShaderPaths.length} 个：'
                            '${s.videoEnhancement.customShaderPaths.map((p) => p.split(RegExp(r'[\\\\/]')).last).join('、')}',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s.videoEnhancement.customShaderPaths.isNotEmpty) ...[
                          CurtainButton(
                            key: const ValueKey('setting-custom-shader-clear'),
                            icon: Icons.close_rounded,
                            label: '清空',
                            variant: CurtainButtonVariant.text,
                            size: CurtainButtonSize.small,
                            onPressed: () => _update(
                              s.copyWith(
                                videoEnhancement: s.videoEnhancement.copyWith(
                                  customShaderPaths: const [],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        CurtainButton(
                          key: const ValueKey('setting-custom-shader-pick'),
                          icon: Icons.auto_awesome_outlined,
                          label: '添加 GLSL',
                          variant: CurtainButtonVariant.secondary,
                          size: CurtainButtonSize.small,
                          onPressed: () async {
                            final files = await openFiles(
                              acceptedTypeGroups: const [
                                XTypeGroup(
                                  label: 'mpv GLSL 着色器',
                                  extensions: VideoEnhancementSettings
                                      .customShaderExtensions,
                                ),
                              ],
                            );
                            if (files.isEmpty) return;
                            final current = settingsRepository.playerSettings;
                            final merged = [
                              ...current.videoEnhancement.customShaderPaths,
                              for (final f in files)
                                if (f.path.isNotEmpty &&
                                    !current.videoEnhancement.customShaderPaths
                                        .contains(f.path))
                                  f.path,
                            ];
                            _update(
                              current.copyWith(
                                videoEnhancement: current.videoEnhancement
                                    .copyWith(customShaderPaths: merged),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                SettingsRow(
                  title: '动漫超分（Anime4K）',
                  description: '专为二次元动画线条优化的 GLSL 超分链，现同时支持 Windows 与 macOS',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-anime4k'),
                    options: [
                      for (final mode in Anime4K.values)
                        PlayerOption(mode.name, mode.label),
                    ],
                    value: s.anime4k.name,
                    onChanged: (v) =>
                        _update(s.copyWith(anime4k: Anime4K.parse(v))),
                  ),
                ),
                SettingsRow(
                  title: '亮度缩放器（scale）',
                  description: 'mpv 亮度平面上采样算法；高画质算法会增加 GPU 负载',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-luma-scaler'),
                    options: VideoEnhancementSettings.lumaScalerOptions,
                    value: s.videoEnhancement.lumaScaler,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(lumaScaler: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '色度缩放器（cscale）',
                  description: '4:2:0 色度平面上采样算法',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-chroma-scaler'),
                    options: VideoEnhancementSettings.chromaScalerOptions,
                    value: s.videoEnhancement.chromaScaler,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(chromaScaler: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '下采样缩放器（dscale）',
                  description: '高分辨率片源缩小到窗口尺寸时使用的滤波算法',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-downscaler'),
                    options: VideoEnhancementSettings.downscalerOptions,
                    value: s.videoEnhancement.downscaler,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(downscaler: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: 'Sigmoid 防振铃缩放',
                  description: '在 Sigmoid 光线空间内缩放，降低高对比度边缘的过冲白边（sigmoid-upscaling）',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-sigmoid-upscaling'),
                    value: s.videoEnhancement.sigmoidUpscaling,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(sigmoidUpscaling: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '精确下采样',
                  description: '缩小高分视频时自适应调整滤波核宽度以减少摩尔纹（correct-downscaling）',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-correct-downscaling'),
                    value: s.videoEnhancement.correctDownscaling,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(correctDownscaling: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '实验性轻量帧插值（mpv tscale）',
                  description:
                      '启用 video-sync=display-resample 与时间轴帧插值，缓解 24fps 影片在 60/120Hz 屏幕上的 3:2 抖动；'
                      '此项为 mpv 原生轻量帧混合，非光流 / AI 运动补帧，若出现音画微抖请关闭',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-interpolation'),
                    value: s.videoEnhancement.interpolation,
                    onChanged: (v) => _update(
                      s.copyWith(
                        videoEnhancement:
                            s.videoEnhancement.copyWith(interpolation: v),
                      ),
                    ),
                  ),
                ),
                if (s.videoEnhancement.interpolation) ...[
                  SettingsRow(
                    title: '插值滤波器（tscale）',
                    description: 'Oversample 最轻量且无重影，Linear / Catmull-Rom 过渡更柔和',
                    trailing: _OptionDropdown(
                      key: const ValueKey('setting-tscale'),
                      options: VideoEnhancementSettings.tscaleOptions,
                      value: s.videoEnhancement.tscale,
                      onChanged: (v) => _update(
                        s.copyWith(
                          videoEnhancement:
                              s.videoEnhancement.copyWith(tscale: v),
                        ),
                      ),
                    ),
                  ),
                  SettingsRow(
                    title: '目标显示器刷新率',
                    description: '向 vo=libmpv 声明显示器刷新率（display-fps-override），自动探测无法识别时可手动指定',
                    trailing: _OptionDropdown(
                      key: const ValueKey('setting-display-fps-override'),
                      options: VideoEnhancementSettings.displayFpsOptions,
                      value: '${s.videoEnhancement.displayFpsOverride}',
                      onChanged: (v) => _update(
                        s.copyWith(
                          videoEnhancement: s.videoEnhancement.copyWith(
                            displayFpsOverride: int.tryParse(v) ?? 0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            SettingsGroup(
              title: '画面',
              children: [
                SettingsRow(
                  title: '画面缩放',
                  description: '画面在窗口中的适配方式，播放中即时生效；「填充」会拉伸、「裁剪」会裁边，均不改变片源',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-scale'),
                    options: PlayerSettings.scaleOptions,
                    value: s.scale,
                    onChanged: (v) => _update(s.copyWith(scale: v)),
                  ),
                ),
                SettingsRow(
                  title: 'HDR 色调映射',
                  description:
                      '内置播放器通过 8-bit 纹理输出（vo=libmpv），HDR 片源会按所选算法实时映射到 SDR 显示器；'
                      '如需真 10-bit HDR 直通或杜比视界 Profile 5，请启用下方「外部 mpv HDR 直通」',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-tone-mapping'),
                    options: PlayerSettings.toneMappingOptions,
                    value: s.toneMapping,
                    onChanged: (v) => _update(s.copyWith(toneMapping: v)),
                  ),
                ),
                SettingsRow(
                  title: 'HDR 动态峰值亮度检测',
                  description: '逐帧分析 HDR 画面亮度（hdr-compute-peak），减少场景明暗突变与高光过曝',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-hdr-compute-peak'),
                    value: s.colorHdr.hdrComputePeak,
                    onChanged: (v) => _update(
                      s.copyWith(colorHdr: s.colorHdr.copyWith(hdrComputePeak: v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '目标显示峰值亮度',
                  description: '手动指定显示器峰值亮度（target-peak）；0 为自动推断',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-hdr-target-peak'),
                    value: s.colorHdr.targetPeak.toDouble(),
                    min: 0,
                    max: ColorHdrSettings.maxTargetPeak.toDouble(),
                    divisions: 20,
                    format: (v) => v <= 0 ? '自动' : '${v.round()} nits',
                    onCommit: (v) {
                      final rounded = v.round();
                      _update(
                        s.copyWith(
                          colorHdr: s.colorHdr.copyWith(
                            targetPeak: rounded <= 50 ? 0 : rounded.clamp(100, 1000),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SettingsRow(
                  title: '色调映射最大提亮',
                  description: '控制暗场 HDR 画面映射后的最大亮度提升倍数（tone-mapping-max-boost）',
                  trailing: _SliderControl(
                    key: const ValueKey('setting-tone-mapping-max-boost'),
                    value: s.colorHdr.toneMappingMaxBoost,
                    min: ColorHdrSettings.minToneMappingMaxBoost,
                    max: ColorHdrSettings.maxToneMappingMaxBoost,
                    divisions: 30,
                    format: (v) => '${v.toStringAsFixed(1)}×',
                    onCommit: (v) => _update(
                      s.copyWith(
                        colorHdr: s.colorHdr.copyWith(
                          toneMappingMaxBoost: double.parse(v.toStringAsFixed(1)),
                        ),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '色域映射模式',
                  description: '广色域（BT.2020 / P3）压缩至目标色域时的色彩处理策略',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-gamut-mapping-mode'),
                    options: ColorHdrSettings.gamutMappingOptions,
                    value: s.colorHdr.gamutMappingMode,
                    onChanged: (v) => _update(
                      s.copyWith(
                        colorHdr: s.colorHdr.copyWith(gamutMappingMode: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '自动加载系统 ICC 校色',
                  description: '自动读取操作系统当前显示器的 ICC 校色文件（icc-profile-auto）',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-icc-profile-auto'),
                    value: s.colorHdr.iccProfileAuto,
                    onChanged: (v) => _update(
                      s.copyWith(
                        colorHdr: s.colorHdr.copyWith(iccProfileAuto: v),
                      ),
                    ),
                  ),
                ),
                if (!s.colorHdr.iccProfileAuto)
                  SettingsRow(
                    title: '自定义 ICC 配置文件',
                    description: s.colorHdr.iccProfilePath.isEmpty
                        ? '可选本地 .icc / .icm 校色文件，仅在关闭自动系统 ICC 时生效'
                        : '当前：${s.colorHdr.iccProfilePath.split(RegExp(r'[\\\\/]')).last}',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s.colorHdr.iccProfilePath.isNotEmpty) ...[
                          CurtainButton(
                            key: const ValueKey('setting-icc-profile-clear'),
                            icon: Icons.close_rounded,
                            label: '清除',
                            variant: CurtainButtonVariant.text,
                            size: CurtainButtonSize.small,
                            onPressed: () => _update(
                              s.copyWith(
                                colorHdr: s.colorHdr.copyWith(iccProfilePath: ''),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        CurtainButton(
                          key: const ValueKey('setting-icc-profile-pick'),
                          icon: Icons.color_lens_outlined,
                          label: s.colorHdr.iccProfilePath.isEmpty ? '选择 ICC' : '更换',
                          variant: CurtainButtonVariant.secondary,
                          size: CurtainButtonSize.small,
                          onPressed: () async {
                            final file = await openFile(
                              acceptedTypeGroups: const [
                                XTypeGroup(
                                  label: 'ICC 色彩配置文件',
                                  extensions: ['icc', 'icm'],
                                ),
                              ],
                            );
                            if (file == null || file.path.isEmpty) return;
                            _update(
                              settingsRepository.playerSettings.copyWith(
                                colorHdr: settingsRepository
                                    .playerSettings
                                    .colorHdr
                                    .copyWith(iccProfilePath: file.path),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                SettingsRow(
                  title: '目标色域',
                  description: '手动指定显示器色域（target-prim），通常保持「自动」即可',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-target-prim'),
                    options: ColorHdrSettings.targetPrimOptions,
                    value: s.colorHdr.targetPrim,
                    onChanged: (v) => _update(
                      s.copyWith(colorHdr: s.colorHdr.copyWith(targetPrim: v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '目标传递曲线',
                  description: '手动指定显示器 Gamma / TRC 曲线（target-trc）',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-target-trc'),
                    options: ColorHdrSettings.targetTrcOptions,
                    value: s.colorHdr.targetTrc,
                    onChanged: (v) => _update(
                      s.copyWith(colorHdr: s.colorHdr.copyWith(targetTrc: v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '输出灰阶范围',
                  description: '电脑显示器通常为 Full (0–255)，部分电视为 Limited (16–235)',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-video-output-levels'),
                    options: ColorHdrSettings.videoOutputLevelsOptions,
                    value: s.colorHdr.videoOutputLevels,
                    onChanged: (v) => _update(
                      s.copyWith(
                        colorHdr: s.colorHdr.copyWith(videoOutputLevels: v),
                      ),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '去色带（Deband）',
                  description: '平滑低码率或 8-bit 暗部画面的色彩断层，会轻微增加 GPU 开销',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-color-deband'),
                    value: s.colorHdr.deband,
                    onChanged: (v) => _update(
                      s.copyWith(colorHdr: s.colorHdr.copyWith(deband: v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '抖动位深',
                  description: '色彩精度转换时的抖动位深（dither-depth）',
                  trailing: _OptionDropdown(
                    key: const ValueKey('setting-dither-depth'),
                    options: ColorHdrSettings.ditherDepthOptions,
                    value: s.colorHdr.ditherDepth,
                    onChanged: (v) => _update(
                      s.copyWith(colorHdr: s.colorHdr.copyWith(ditherDepth: v)),
                    ),
                  ),
                ),
                SettingsRow(
                  title: '外部 mpv 启用 HDR / 杜比视界直通',
                  description:
                      '当检测到 HDR10 / HLG / 杜比视界并移交外部 mpv 播放时，'
                      '自动附加 --vo=gpu-next --target-colorspace-hint=yes 以开启原生 10-bit HDR 与 DV 渲染',
                  trailing: Switch.adaptive(
                    key: const ValueKey('setting-external-mpv-hdr'),
                    value: s.colorHdr.externalMpvHdrPassthrough,
                    onChanged: (v) => _update(
                      s.copyWith(
                        colorHdr: s.colorHdr.copyWith(
                          externalMpvHdrPassthrough: v,
                        ),
                      ),
                    ),
                  ),
                ),
                for (final item in [
                  ('亮度', s.brightness, (int v) => s.copyWith(brightness: v)),
                  ('对比度', s.contrast, (int v) => s.copyWith(contrast: v)),
                  ('饱和度', s.saturation, (int v) => s.copyWith(saturation: v)),
                  ('伽马', s.gamma, (int v) => s.copyWith(gamma: v)),
                ]) ...[
                  SettingsRow(
                    title: item.$1,
                    description: '色彩补偿，0 为原始画面',
                    trailing: _SliderControl(
                      key: ValueKey('setting-picture-${item.$1}'),
                      value: item.$2.toDouble(),
                      min: PlayerSettings.minPicture.toDouble(),
                      max: PlayerSettings.maxPicture.toDouble(),
                      divisions: 40,
                      format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                      onCommit: (v) => _update(item.$3(v.round())),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}

class _OptionDropdown extends StatelessWidget implements SettingsOptionLabels {
  final List<PlayerOption> options;
  final String value;
  final ValueChanged<String>? onChanged;

  const _OptionDropdown({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  @override
  Iterable<String> get optionLabels => options.map((option) => option.label);

  @override
  Widget build(BuildContext context) {
    final selected = options.any((o) => o.value == value)
        ? value
        : options.first.value;
    return SettingsSelect<String>(
      value: selected,
      options: {for (final option in options) option.value: option.label},
      onChanged: onChanged == null
          ? null
          : (next) {
              if (next != selected) onChanged!(next);
            },
    );
  }
}

/// 拖动过程中只更新本地显示，松手后才提交（避免拖动期间高频写盘与频繁设置 mpv 属性）
class _SliderControl extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double) format;
  final ValueChanged<double>? onCommit;
  final String? semanticLabel;

  const _SliderControl({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    required this.onCommit,
    this.semanticLabel,
  });

  @override
  State<_SliderControl> createState() => _SliderControlState();
}

class _SliderControlState extends State<_SliderControl> {
  /// 拖动中 / 已提交但外部值尚未更新时显示的本地值
  double? _dragValue;

  @override
  void didUpdateWidget(covariant _SliderControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value || widget.onCommit == null) {
      _dragValue = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = (_dragValue ?? widget.value)
        .clamp(widget.min, widget.max)
        .toDouble();
    final onCommit = widget.onCommit;
    final slider = Slider(
      value: value,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      semanticFormatterCallback: widget.format,
      onChanged: onCommit == null ? null : (v) => setState(() => _dragValue = v),
      onChangeEnd: onCommit == null
          ? null
          : (v) {
              if (v == widget.value) {
                setState(() => _dragValue = null);
              } else {
                onCommit(v);
              }
            },
    );
    return SizedBox(
      width: _kSliderWidth,
      child: Row(
        children: [
          Expanded(
            // 滚出视口时，滑块及其浮层必须一起移出语义树。
            child: Overlay.wrap(
              alwaysSizeToContent: true,
              clipBehavior: Clip.none,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: context.palette.ink,
                  inactiveTrackColor: context.palette.ctl,
                  thumbColor: context.palette.t1,
                  overlayShape: SliderComponentShape.noOverlay,
                  tickMarkShape: SliderTickMarkShape.noTickMark,
                  trackHeight: 3,
                ),
                child: widget.semanticLabel == null
                    ? slider
                    : MergeSemantics(
                        child: Semantics(
                          label: widget.semanticLabel,
                          child: slider,
                        ),
                      ),
              ),
            ),
          ),
          SizedBox(
            width:
                64 *
                (MediaQuery.textScalerOf(context).scale(AppType.label) /
                        AppType.label)
                    .clamp(1, 2),
            child: Text(
              widget.format(value),
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: AppType.label,
                color: context.palette.t2,
                fontFeatures: AppType.numbers,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerApplicationStatus extends StatelessWidget {
  final PlayerSettingsApplication? application;
  const _PlayerApplicationStatus({this.application});

  @override
  Widget build(BuildContext context) {
    final app = application;
    if (app == null) {
      return const SettingsInfo(
        icon: Icons.info_outline_rounded,
        child: Text('尚未连接播放器，不能确认参数应用状态。'),
      );
    }
    return StreamBuilder<SettingsApplicationState>(
      stream: app.states,
      initialData: app.state,
      builder: (context, snapshot) {
        final state = snapshot.data ?? app.state;
        final message = switch (state.phase) {
          SettingsApplicationPhase.waiting => '等待播放器初始化，参数尚未确认。',
          SettingsApplicationPhase.applying => '正在应用并确认播放器参数…',
          SettingsApplicationPhase.confirmed => '播放器已回读确认即时参数。',
          SettingsApplicationPhase.failed => '部分播放器参数未确认，请查看失败项。',
          SettingsApplicationPhase.closed => '播放器已关闭，参数不再应用。',
        };
        final failed = state.failures.isNotEmpty;
        return SettingsInfo(
          icon: failed
              ? Icons.warning_amber_rounded
              : Icons.info_outline_rounded,
          color: failed ? context.palette.warning : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message,
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w600,
                  color: failed ? context.palette.warning : context.palette.t1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '参数确认不代表正在使用硬解；实际解码与画面效果需播放验证。默认音量仅在初始化时应用，默认倍速每次起播应用。',
                style: TextStyle(
                  fontSize: AppType.body,
                  color: context.palette.textSub,
                ),
              ),
              if (state.defaultsPending)
                Text(
                  '默认音量已修改，下次初始化播放器时应用，不改变当前播放。',
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: context.palette.textSub,
                  ),
                ),
              for (final failure in state.failures.entries)
                Text(
                  '${failure.key}：${failure.value}',
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: context.palette.warning,
                  ),
                ),
              if (state.failures.isNotEmpty)
                TextButton(
                  onPressed: state.canRetry
                      ? () => unawaited(app.retry())
                      : null,
                  child: const Text('重试应用'),
                ),
            ],
          ),
        );
      },
    );
  }
}
