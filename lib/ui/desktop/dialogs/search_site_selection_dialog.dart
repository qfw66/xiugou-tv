import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/config_repository.dart';
import '../../../core/settings/settings_repository.dart';
import '../widgets/app_message.dart';
import '../../../core/config/models/vod_config.dart';
import '../components/curtain_button.dart';
import 'app_dialog.dart';

/// Both the settings row and title suggestions use the same availability rules.
String? aggregateSearchSitesUnavailableReason(
  ConfigRepository config,
  SettingsRepository settings,
) {
  if (settings.searchReadFailed) {
    return '搜索偏好读取失败，请在设置中修复文件并重新读取';
  }
  if (!settings.searchPreferences.aggregate) {
    return '聚合搜索已关闭，请先在设置中开启';
  }
  if (config.currentConfigIdentity == null ||
      config.currentVodConfig.searchableSites.isEmpty) {
    return '当前配置没有可搜索的站点';
  }
  return null;
}

/// Save against the configuration that opened the picker, using the latest
/// preferences so unrelated edits made while the dialog was open survive.
Future<bool> chooseAggregateSearchSites({
  required BuildContext context,
  required ConfigRepository configRepository,
  required SettingsRepository settingsRepository,
}) async {
  final reason = aggregateSearchSitesUnavailableReason(
    configRepository,
    settingsRepository,
  );
  if (reason != null) {
    showAppMessage(reason);
    return false;
  }
  final configId = configRepository.currentConfigIdentity!;
  final sites = configRepository.currentVodConfig.searchableSites.toList();
  final keys = sites.map((site) => site.key).toSet();
  final current = settingsRepository.searchPreferences.aggregateSitesFor(configId);
  final selected = await showAppDialog<Set<String>>(
    context: context,
    builder: (_) => SearchSiteSelectionDialog(
      sites: sites,
      selectedKeys: current?.intersection(keys) ?? keys,
    ),
  );
  if (selected == null || !context.mounted) return false;
  if (configId != configRepository.currentConfigIdentity) {
    showAppMessage('配置源已切换，请重新选择搜索站点');
    return false;
  }
  final unavailable = aggregateSearchSitesUnavailableReason(
    configRepository,
    settingsRepository,
  );
  if (unavailable != null) {
    showAppMessage(unavailable);
    return false;
  }
  final available = configRepository.currentVodConfig.searchableSites
      .map((site) => site.key)
      .toSet();
  final all = keys.isNotEmpty && selected.containsAll(keys);
  try {
    await settingsRepository.updateSearchPreferences(
      settingsRepository.searchPreferences.withAggregateSites(
        configId,
        all ? null : selected.intersection(available),
      ),
    );
    return true;
  } catch (_) {
    if (context.mounted) {
      showAppMessage(
        '搜索设置尚未保存到磁盘，修改暂留本次会话。',
        type: AppMessageType.error,
        action: AppMessageAction(
          label: '重试保存',
          onPressed: () => unawaited(_retrySearchSiteSave(settingsRepository)),
        ),
      );
    }
    return false;
  }
}

Future<void> _retrySearchSiteSave(SettingsRepository settings) async {
  try {
    await settings.retryFailedSaves();
  } catch (_) {
    showAppMessage('搜索设置保存失败，请检查存储后重试', type: AppMessageType.error);
  }
}

class SearchSiteSelectionDialog extends StatefulWidget {
  const SearchSiteSelectionDialog({
    super.key,
    required this.sites,
    required this.selectedKeys,
  });

  final List<Site> sites;
  final Set<String> selectedKeys;

  @override
  State<SearchSiteSelectionDialog> createState() =>
      _SearchSiteSelectionDialogState();
}

class _SearchSiteSelectionDialogState extends State<SearchSiteSelectionDialog> {
  late final TextEditingController _searchController;
  late final Set<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _selected = {...widget.selectedKeys};
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sites = widget.sites
        .where((site) {
          final query = _query.toLowerCase();
          return query.isEmpty ||
              site.name.toLowerCase().contains(query) ||
              site.key.toLowerCase().contains(query);
        })
        .toList(growable: false);
    final allSelected =
        widget.sites.isNotEmpty &&
        widget.sites.every((site) => _selected.contains(site.key));

    return CurtainDialog(
      title: '聚合搜索站点',
      width: 568,
      scroll: false,
      body: SizedBox(
        height: 440,
        child: Column(
          children: [
            const Text('不选择站点将暂停聚合搜索；全选会跟随当前配置的可搜索站点。'),
            const SizedBox(height: 8),
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value.trim()),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索站点名称或 key',
              ),
            ),
            Row(
              children: [
                Text('${_selected.length}/${widget.sites.length} 个站点'),
                const Spacer(),
                TextButton(
                  onPressed: widget.sites.isEmpty
                      ? null
                      : () => setState(() {
                          if (allSelected) {
                            _selected.clear();
                          } else {
                            _selected
                              ..clear()
                              ..addAll(widget.sites.map((site) => site.key));
                          }
                        }),
                  child: Text(allSelected ? '取消全选' : '全选'),
                ),
              ],
            ),
            Expanded(
              child: sites.isEmpty
                  ? Center(
                      child: Text(
                        widget.sites.isEmpty ? '没有可搜索的站点' : '没有匹配的站点',
                      ),
                    )
                  : ListView.builder(
                      itemCount: sites.length,
                      itemBuilder: (context, index) {
                        final site = sites[index];
                        return CheckboxListTile(
                          dense: true,
                          value: _selected.contains(site.key),
                          title: Text(
                            site.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            site.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: (value) => setState(() {
                            if (value == true) {
                              _selected.add(site.key);
                            } else {
                              _selected.remove(site.key);
                            }
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        CurtainButton(
          variant: CurtainButtonVariant.secondary,
          onPressed: () => Navigator.pop(context),
          label: '取消',
        ),
        CurtainButton(
          onPressed: () => Navigator.pop(context, Set<String>.of(_selected)),
          label: '确定',
        ),
      ],
    );
  }
}
