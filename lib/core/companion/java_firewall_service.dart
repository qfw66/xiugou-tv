import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Full executable paths only. Never match a Java installation directory, a
/// filename, a wildcard application rule, or another installation of Java.
String? normalizedJavaFirewallPath(String? value) {
  if (value == null || value.isEmpty || value.contains('\u0000') ||
      value.contains('\r') || value.contains('\n')) return null;
  var path = value.replaceAll('/', r'\');
  if (path.startsWith('\\\\?\\')) path = path.substring(4);
  final windows = p.Context(style: p.Style.windows);
  if (!RegExp(r'^[a-zA-Z]:\\').hasMatch(path) ||
      path.contains('*') || path.contains('?') || path.contains('"') ||
      windows.basename(path).toLowerCase() != 'java.exe') {
    return null;
  }
  return windows.normalize(path).toLowerCase();
}

bool matchesJavaFirewallPath(String? application, String? executable) {
  final expected = normalizedJavaFirewallPath(executable);
  return expected != null && normalizedJavaFirewallPath(application) == expected;
}

class JavaFirewallTarget {
  const JavaFirewallTarget({
    required this.javaPath,
    required this.launchRevision,
    this.processId,
  });

  final String javaPath;
  final int launchRevision;
  final int? processId;

  bool sameExecution(JavaFirewallTarget? other) =>
      other != null && launchRevision == other.launchRevision &&
      processId == other.processId &&
      matchesJavaFirewallPath(javaPath, other.javaPath);

  Map<String, Object?> toMap() => {
    'javaPath': javaPath,
    'processId': processId,
    'launchRevision': launchRevision,
  };
}

enum JavaFirewallStatus {
  ok, repaired, none, policy, uacCancelled, noPrivilege, stale, unavailable, failed,
}

JavaFirewallStatus _status(Object? value) => switch (value) {
  'ok' => JavaFirewallStatus.ok,
  'repaired' => JavaFirewallStatus.repaired,
  'none' => JavaFirewallStatus.none,
  'policy' => JavaFirewallStatus.policy,
  'uacCancelled' => JavaFirewallStatus.uacCancelled,
  'noPrivilege' => JavaFirewallStatus.noPrivilege,
  'stale' => JavaFirewallStatus.stale,
  'unavailable' => JavaFirewallStatus.unavailable,
  _ => JavaFirewallStatus.failed,
};

class JavaFirewallRule {
  const JavaFirewallRule({
    required this.name,
    required this.displayName,
    required this.applicationPath,
    required this.fingerprint,
    required this.direction,
    required this.profiles,
    required this.protocol,
    required this.localPorts,
    required this.remotePorts,
    required this.localAddresses,
    required this.remoteAddresses,
    required this.policySourceType,
    this.interfaces = 'Any',
    this.interfaceTypes = 'Any',
    this.service = 'Any',
    this.enabled = true,
    this.action = 'Block',
    this.effective = true,
  });

  factory JavaFirewallRule.fromMap(Map<dynamic, dynamic> value) =>
      JavaFirewallRule(
        name: value['name'] as String? ?? '',
        displayName: value['displayName'] as String? ?? '',
        applicationPath: value['applicationPath'] as String? ?? '',
        fingerprint: value['fingerprint'] as String? ?? '',
        direction: value['direction'] as String? ?? '',
        profiles: value['profiles'] as String? ?? '',
        protocol: value['protocol'] as String? ?? '',
        localPorts: value['localPorts'] as String? ?? '',
        remotePorts: value['remotePorts'] as String? ?? '',
        localAddresses: value['localAddresses'] as String? ?? '',
        remoteAddresses: value['remoteAddresses'] as String? ?? '',
        policySourceType: value['policySourceType'] as String? ?? '',
        interfaces: value['interfaces'] as String? ?? '',
        interfaceTypes: value['interfaceTypes'] as String? ?? '',
        service: value['service'] as String? ?? '',
        enabled: value['enabled'] == true,
        action: value['action'] as String? ?? '',
        effective: value['effective'] == true,
      );

  final String name;
  final String displayName;
  final String applicationPath;
  final String fingerprint;
  final String direction;
  final String profiles;
  final String protocol;
  final String localPorts;
  final String remotePorts;
  final String localAddresses;
  final String remoteAddresses;
  final String interfaces;
  final String interfaceTypes;
  final String service;
  final String policySourceType;
  final bool enabled;
  final String action;
  final bool effective;

  bool blocks(JavaFirewallTarget target) => enabled && effective &&
      action.toLowerCase() == 'block' && name.isNotEmpty &&
      RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(fingerprint) &&
      matchesJavaFirewallPath(applicationPath, target.javaPath);

  String get scope => '$direction · $profiles · $protocol\n'
      '本地端口：$localPorts；远程端口：$remotePorts\n'
      '本地地址：$localAddresses；远程地址：$remoteAddresses\n'
      '接口：$interfaces；接口类型：$interfaceTypes；服务：$service';

  Map<String, Object?> toConfirmation() => {
    'name': name,
    'fingerprint': fingerprint,
  };
}

class JavaFirewallSnapshot {
  const JavaFirewallSnapshot({
    required this.target,
    required this.status,
    this.rules = const [],
    this.targetToken = '',
    this.policyRestricted = false,
    this.detail = '',
  });

  final JavaFirewallTarget target;
  final JavaFirewallStatus status;
  final List<JavaFirewallRule> rules;
  // Native executable hash/timestamps + process creation time, checked after UAC.
  final String targetToken;
  final bool policyRestricted;
  final String detail;

  List<JavaFirewallRule> get matchingRules =>
      rules.where((rule) => rule.blocks(target)).toList(growable: false);
}

class JavaFirewallRepairResult {
  const JavaFirewallRepairResult(this.status, {
    this.detail = '',
    this.rollbackRecord = '',
  });

  final JavaFirewallStatus status;
  final String detail;
  /// Administrator-protected registry record with original rule/filter state.
  final String rollbackRecord;
}

abstract interface class JavaFirewallPlatform {
  Future<JavaFirewallSnapshot> inspect(JavaFirewallTarget target);
  Future<JavaFirewallRepairResult> repair(JavaFirewallSnapshot approved);
  Future<bool> openSettings();
}

class MethodChannelJavaFirewallPlatform implements JavaFirewallPlatform {
  MethodChannelJavaFirewallPlatform({MethodChannel? channel, bool? isWindows})
      : _channel = channel ?? const MethodChannel('xiugou/java_firewall'),
        _isWindows = isWindows ?? Platform.isWindows;

  final MethodChannel _channel;
  final bool _isWindows;

  Future<Map<dynamic, dynamic>> _call(String method,
      [Map<String, Object?>? arguments]) async {
    if (!_isWindows) return {'status': 'unavailable'};
    try {
      final raw = await _channel.invokeMethod<dynamic>(method, arguments);
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is Map) return decoded;
      return {'status': 'failed', 'detail': '防火墙返回的数据无效'};
    } on MissingPluginException {
      return {'status': 'unavailable', 'detail': '当前程序未提供 Windows 防火墙通道'};
    } on PlatformException catch (error) {
      return {'status': 'failed', 'detail': error.message ?? error.code};
    } on FormatException {
      return {'status': 'failed', 'detail': '防火墙返回的数据无效'};
    }
  }

  /// Read the image of the owned child, including PATH shims/symlinks. This is
  /// diagnostics only and is safe during startup without any user prompt.
  Future<String?> resolveProcessJava(int processId) async {
    try {
      final value = await _call('resolveProcessJava', {'processId': processId});
      final path = value['javaPath'];
      return path is String && normalizedJavaFirewallPath(path) != null ? path : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<JavaFirewallSnapshot> inspect(JavaFirewallTarget target) async {
    if (normalizedJavaFirewallPath(target.javaPath) == null) {
      return JavaFirewallSnapshot(target: target, status: JavaFirewallStatus.stale);
    }
    final value = await _call('inspect', target.toMap());
    final nativePath = value['javaPath'];
    if (nativePath is String &&
        !matchesJavaFirewallPath(nativePath, target.javaPath)) {
      return JavaFirewallSnapshot(target: target, status: JavaFirewallStatus.stale);
    }
    return JavaFirewallSnapshot(
      target: target,
      status: _status(value['status']),
      rules: [
        for (final rule in value['rules'] as List? ?? const [])
          if (rule is Map) JavaFirewallRule.fromMap(rule),
      ],
      targetToken: value['targetToken'] as String? ?? '',
      policyRestricted: value['policyRestricted'] == true,
      detail: value['detail'] as String? ?? '',
    );
  }

  @override
  Future<JavaFirewallRepairResult> repair(JavaFirewallSnapshot approved) async {
    if (approved.matchingRules.isEmpty || approved.targetToken.isEmpty) {
      return const JavaFirewallRepairResult(JavaFirewallStatus.stale);
    }
    final value = await _call('repair', {
      ...approved.target.toMap(),
      'targetToken': approved.targetToken,
      'rules': [for (final rule in approved.matchingRules) rule.toConfirmation()],
    });
    return JavaFirewallRepairResult(
      _status(value['status']),
      detail: value['detail'] as String? ?? '',
      rollbackRecord: value['rollbackRecord'] as String? ?? '',
    );
  }

  @override
  Future<bool> openSettings() async => (await _call('openSettings'))['opened'] == true;
}

enum JavaFirewallChoice { allowAndRetry, openSettings, notNow }
enum JavaFirewallFailureKind { connection, networkLoad }

/// Created only after a real operation fails. Automatic prewarming must pass
/// explicitUserAction=false (or simply not call recovery).
class JavaFirewallFailure {
  const JavaFirewallFailure({
    required this.target,
    required this.kind,
    required this.explicitUserAction,
    required this.operation,
    this.isCancelled,
  });

  final JavaFirewallTarget target;
  final JavaFirewallFailureKind kind;
  final bool explicitUserAction;
  final String operation;
  final bool Function()? isCancelled;
  bool get cancelled => isCancelled?.call() ?? false;
}

typedef JavaFirewallRecoveryCallback = Future<bool> Function(JavaFirewallFailure failure);

enum JavaFirewallRecoveryKind {
  repaired, noRulesAfterConsent, notApplicable, declined, cancelled,
  stale, settingsOpened, failed,
}

class JavaFirewallRecoveryResult {
  const JavaFirewallRecoveryResult(this.kind, {this.repair});

  final JavaFirewallRecoveryKind kind;
  final JavaFirewallRepairResult? repair;
  bool get canRetry => kind == JavaFirewallRecoveryKind.repaired ||
      kind == JavaFirewallRecoveryKind.noRulesAfterConsent;
}

class _FirewallAttempt {
  _FirewallAttempt(this.target, JavaFirewallFailure first) : requests = [first];
  final JavaFirewallTarget target;
  final List<JavaFirewallFailure> requests;
  late Future<JavaFirewallRecoveryResult> future;
  bool get hasActiveRequest => requests.any((request) => !request.cancelled);
}

/// Own one instance in the main application. All foreground sites share it;
/// declining consumes only that attempt, never a durable authorization flag.
class JavaFirewallRecovery {
  JavaFirewallRecovery({
    required this.platform,
    required this.currentTarget,
    required this.prompt,
    this.onResult,
  });

  final JavaFirewallPlatform platform;
  final JavaFirewallTarget? Function() currentTarget;
  final Future<JavaFirewallChoice> Function(JavaFirewallSnapshot) prompt;
  final Future<void> Function(JavaFirewallRecoveryResult)? onResult;
  _FirewallAttempt? _pending;

  Future<JavaFirewallRecoveryResult> recover(JavaFirewallFailure failure) async {
    if (!failure.explicitUserAction || failure.cancelled ||
        normalizedJavaFirewallPath(failure.target.javaPath) == null) {
      return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.notApplicable);
    }
    if (!failure.target.sameExecution(currentTarget())) {
      return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale);
    }
    var attempt = _pending;
    if (attempt != null) {
      if (!attempt.target.sameExecution(failure.target)) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale);
      }
      attempt.requests.add(failure);
    } else {
      attempt = _FirewallAttempt(failure.target, failure);
      _pending = attempt;
      final active = attempt;
      active.future = _recover(active).whenComplete(() {
        if (identical(_pending, active)) _pending = null;
      });
    }
    final result = await attempt.future;
    return failure.cancelled
        ? const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.cancelled)
        : result;
  }

  bool _current(_FirewallAttempt attempt) =>
      attempt.hasActiveRequest && attempt.target.sameExecution(currentTarget());

  Future<JavaFirewallRecoveryResult> _recover(_FirewallAttempt attempt) async {
    try {
      final snapshot = await platform.inspect(attempt.target);
      if (!_current(attempt)) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale);
      }
      if (!snapshot.target.sameExecution(attempt.target) || snapshot.targetToken.isEmpty ||
          snapshot.status != JavaFirewallStatus.ok || snapshot.matchingRules.isEmpty) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.notApplicable);
      }
      final choice = await prompt(snapshot);
      if (!_current(attempt)) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale);
      }
      if (choice == JavaFirewallChoice.notNow) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.declined);
      }
      if (choice == JavaFirewallChoice.openSettings) {
        final opened = await platform.openSettings();
        return JavaFirewallRecoveryResult(opened
            ? JavaFirewallRecoveryKind.settingsOpened : JavaFirewallRecoveryKind.failed);
      }
      final refreshed = await platform.inspect(attempt.target);
      if (!_current(attempt) || !refreshed.target.sameExecution(attempt.target) ||
          refreshed.targetToken != snapshot.targetToken) {
        return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale);
      }
      JavaFirewallRecoveryResult? changed;
      if (refreshed.policyRestricted || refreshed.matchingRules.any(
          (rule) => rule.policySourceType.toLowerCase() != 'local')) {
        changed = const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.failed,
          repair: JavaFirewallRepairResult(JavaFirewallStatus.policy));
      } else if (refreshed.status == JavaFirewallStatus.none && refreshed.matchingRules.isEmpty) {
        changed = const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.noRulesAfterConsent,
          repair: JavaFirewallRepairResult(JavaFirewallStatus.none));
      } else {
        final approved = {for (final rule in snapshot.matchingRules) rule.name: rule.fingerprint};
        final rules = refreshed.matchingRules;
        if (refreshed.status != JavaFirewallStatus.ok ||
            approved.length != snapshot.matchingRules.length || rules.length != approved.length ||
            rules.any((rule) => approved[rule.name] != rule.fingerprint)) {
          changed = const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale,
            repair: JavaFirewallRepairResult(JavaFirewallStatus.stale));
        }
      }
      if (changed != null) {
        await onResult?.call(changed);
        return changed;
      }
      // The platform compares the complete approved rule fingerprints and the
      // executable/process identity again before making any elevated changes.
      final repair = await platform.repair(snapshot);
      if (!_current(attempt)) {
        return JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale, repair: repair);
      }
      var result = JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.failed, repair: repair);
      if (repair.status == JavaFirewallStatus.repaired || repair.status == JavaFirewallStatus.none) {
        final after = await platform.inspect(attempt.target);
        if (!_current(attempt)) {
          return JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale, repair: repair);
        }
        if (after.targetToken != snapshot.targetToken) {
          return JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.stale,
            repair: JavaFirewallRepairResult(JavaFirewallStatus.stale,
              rollbackRecord: repair.rollbackRecord));
        }
        if ((after.status == JavaFirewallStatus.ok || after.status == JavaFirewallStatus.none) &&
            !after.policyRestricted && after.matchingRules.isEmpty) {
          result = JavaFirewallRecoveryResult(
            repair.status == JavaFirewallStatus.repaired
                ? JavaFirewallRecoveryKind.repaired : JavaFirewallRecoveryKind.noRulesAfterConsent,
            repair: repair,
          );
        } else {
          result = JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.failed,
            repair: JavaFirewallRepairResult(
              after.policyRestricted ? JavaFirewallStatus.policy : JavaFirewallStatus.failed,
              detail: '回读时阻止规则仍然有效，或无法确认防火墙状态，请稍后重试。',
              rollbackRecord: repair.rollbackRecord,
            ));
        }
      }
      await onResult?.call(result);
      return result;
    } catch (_) {
      // A diagnostics/UI/channel failure must never replace the source error.
      return const JavaFirewallRecoveryResult(JavaFirewallRecoveryKind.failed);
    }
  }
}
