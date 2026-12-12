part of 'settings_page.dart';

class OutboundProxySettingsCard extends StatefulWidget {
  const OutboundProxySettingsCard({
    super.key,
    required this.settingsRepository,
  });

  final SettingsRepository settingsRepository;

  @override
  State<OutboundProxySettingsCard> createState() =>
      _OutboundProxySettingsCardState();
}

class _OutboundProxySettingsCardState extends State<OutboundProxySettingsCard> {
  late final _stream = widget.settingsRepository.networkPreferencesStream;
  final _form = GlobalKey<FormState>();
  final _addressFocus = FocusNode();
  OutboundProxyMode? _selection;
  int _edit = 0;
  bool _saving = false;

  static const _labels = {
    OutboundProxyMode.legacy: '沿用原策略',
    OutboundProxyMode.direct: '直连（不使用代理）',
    OutboundProxyMode.system: 'Windows 手动 HTTP 代理',
    OutboundProxyMode.manual: '自定义 HTTP 代理',
  };

  @override
  void dispose() {
    _addressFocus.dispose();
    super.dispose();
  }

  void _pick(OutboundProxyMode? mode) {
    final repository = widget.settingsRepository;
    if (repository.networkReadFailed || mode == null) return;
    if (mode == OutboundProxyMode.manual) {
      setState(() {
        _edit++;
        _selection = mode;
        _saving = false;
      });
      return;
    }
    unawaited(_save(mode));
  }

  void _applyManual() {
    if (_saving || widget.settingsRepository.networkReadFailed) return;
    final form = _form.currentState;
    if (form == null) return;
    if (!form.validate()) {
      _addressFocus.requestFocus();
      return;
    }
    form.save();
  }

  Future<void> _save(OutboundProxyMode mode, {String? address}) async {
    final repository = widget.settingsRepository;
    final edit = ++_edit;
    setState(() {
      _selection = mode;
      _saving = true;
    });
    await _saveWithStatus(
      repository.updateNetworkPreferences(
        repository.editableNetworkPreferences.copyWith(
          proxyMode: mode,
          customProxyAddress: address,
        ),
      ),
    );
    if (mounted && edit == _edit) {
      setState(() {
        _saving = false;
        // A failed manual apply keeps its editor available for the same-value retry.
        if (mode != OutboundProxyMode.manual || repository.networkPreferences.proxyMode == mode) {
          _selection = null;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<NetworkPreferences>(
    stream: _stream,
    builder: (context, _) {
      final repository = widget.settingsRepository;
      final current = repository.networkPreferences;
      final readFailed = repository.networkReadFailed;
      final selected = _selection ?? current.proxyMode;
      return SettingsRow(
        title: '应用内 HTTP 代理',
        controlWidth: 240,
        trailing: SettingsSelect<OutboundProxyMode>(
          controlKey: const ValueKey('setting-outbound-proxy-mode'),
          label: '代理模式',
          value: selected,
          options: _labels,
          onChanged: readFailed ? null : _pick,
        ),
        description: readFailed ? '网络偏好读取失败，原文件已保留。' : '',
        descriptionColor: readFailed ? context.palette.warning : null,
        footer: !readFailed && selected == OutboundProxyMode.manual
            ? _manualAddress(current)
            : null,
      );
    },
  );

  Widget _manualAddress(NetworkPreferences current) {
    const addressLabel = '代理地址（主机:端口）';
    final field = SettingsSearchTarget(
      title: addressLabel,
      child: KeyedSubtree(
        key: const ValueKey('setting-outbound-proxy-address'),
        child: TextFormField(
          key: ValueKey(current.customProxyAddress),
          initialValue: current.customProxyAddress,
          focusNode: _addressFocus,
          enabled: !_saving,
          autocorrect: false,
          enableSuggestions: false,
          validator: (value) =>
              NetworkPreferences.validateCustomProxyAddress(value ?? ''),
          onSaved: (value) => unawaited(
            _save(OutboundProxyMode.manual, address: value!.trim()),
          ),
          onFieldSubmitted: (_) => _applyManual(),
          decoration: InputDecoration(
            labelText: addressLabel,
            hintText: '127.0.0.1:8080',
            prefixIcon: const Icon(Icons.dns_outlined, size: 16),
            prefixIconConstraints: const BoxConstraints(minWidth: 36),
            helperText: current.proxyMode != OutboundProxyMode.manual
                ? '未应用'
                : current.manualProxyEndpoint == null
                ? '自定义代理地址无效'
                : null,
            errorMaxLines: 3,
          ),
        ),
      ),
    );
    return Form(
      key: _form,
      child: SettingsFieldActions(
        field: field,
        action: CurtainButton(
          key: const ValueKey('setting-outbound-proxy-apply'),
          onPressed: _saving ? null : _applyManual,
          label: '应用',
          variant: CurtainButtonVariant.secondary,
        ),
      ),
    );
  }
}
