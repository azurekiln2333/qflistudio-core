import 'dart:io';

/// 单个 DoH (DNS-over-HTTPS) 节点配置。
class DohEndpoint {
  const DohEndpoint({
    required this.id,
    required this.name,
    required this.url,
    this.bootstrapIps = const <String>[],
    this.isPreset = false,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String url;

  /// 用于解析 DoH 域名本身的引导 IP，避免系统 DNS 污染影响 DoH 握手。
  final List<String> bootstrapIps;

  /// 是否为内置预置节点。预置节点不可删除，可切换选中或启用状态。
  final bool isPreset;

  /// 是否参与解析与故障回退。
  final bool enabled;

  Uri? get parsedUri => Uri.tryParse(url);

  DohEndpoint copyWith({
    String? id,
    String? name,
    String? url,
    List<String>? bootstrapIps,
    bool? isPreset,
    bool? enabled,
  }) {
    return DohEndpoint(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      bootstrapIps: bootstrapIps == null
          ? this.bootstrapIps
          : List<String>.unmodifiable(bootstrapIps),
      isPreset: isPreset ?? this.isPreset,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'url': url,
    if (bootstrapIps.isNotEmpty) 'bootstrapIps': bootstrapIps,
    'isPreset': isPreset,
    'enabled': enabled,
  };

  static DohEndpoint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    final name = (raw['name'] as String? ?? '').trim();
    final url = (raw['url'] as String? ?? '').trim();
    if (id.isEmpty || validateName(name) != null || validateUrl(url) != null) {
      return null;
    }
    final bootstrapIps = <String>[];
    final rawIps = raw['bootstrapIps'];
    if (rawIps is List) {
      for (final item in rawIps) {
        if (item is! String) continue;
        final trimmed = item.trim();
        if (trimmed.isNotEmpty && InternetAddress.tryParse(trimmed) != null) {
          bootstrapIps.add(trimmed);
        }
      }
    }
    return DohEndpoint(
      id: id,
      name: name,
      url: url,
      bootstrapIps: List<String>.unmodifiable(bootstrapIps),
      isPreset: raw['isPreset'] == true,
      enabled: raw['enabled'] as bool? ?? true,
    );
  }

  /// 校验节点名称。返回 null 表示合法。
  static String? validateName(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return '请输入节点名称';
    }
    if (trimmed.length > 64) {
      return '节点名称不能超过 64 个字符';
    }
    return null;
  }

  /// 校验 DoH Endpoint URL：仅允许合法的 https:// 地址且必须包含主机名。
  static String? validateUrl(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return '请输入 DoH Endpoint URL';
    }
    if (RegExp(r'\s').hasMatch(trimmed)) {
      return 'URL 不能包含空白字符';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        !uri.hasAuthority ||
        uri.host.isEmpty) {
      return '仅支持合法的 https:// 地址';
    }
    return null;
  }

  /// 解析并校验逗号/空格分隔的 Bootstrap IP 字符串。
  static ({List<String> ips, String? error}) parseBootstrapIps(String? raw) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) {
      return (ips: const <String>[], error: null);
    }
    final parts = text
        .split(RegExp(r'[\s,，;；]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final ips = <String>[];
    for (final part in parts) {
      if (InternetAddress.tryParse(part) == null) {
        return (ips: const <String>[], error: '无效的 Bootstrap IP：$part');
      }
      if (!ips.contains(part)) {
        ips.add(part);
      }
    }
    return (ips: List<String>.unmodifiable(ips), error: null);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DohEndpoint) return false;
    if (id != other.id ||
        name != other.name ||
        url != other.url ||
        isPreset != other.isPreset ||
        enabled != other.enabled ||
        bootstrapIps.length != other.bootstrapIps.length) {
      return false;
    }
    for (var i = 0; i < bootstrapIps.length; i++) {
      if (bootstrapIps[i] != other.bootstrapIps[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    url,
    isPreset,
    enabled,
    Object.hashAll(bootstrapIps),
  );
}

/// 全局 DoH DNS 配置。
class DohConfig {
  DohConfig({
    required this.enabled,
    required this.selectedId,
    required List<DohEndpoint> endpoints,
  }) : endpoints = List<DohEndpoint>.unmodifiable(endpoints);

  static const String alidnsId = 'preset-alidns';
  static const String dnspodId = 'preset-dnspod';
  static const String cloudflareId = 'preset-cloudflare';
  static const String googleId = 'preset-google';

  /// 内置预置 DoH 节点列表（国内 + 国际可靠节点，附带 bootstrap IP）。
  static const List<DohEndpoint> defaultPresets = <DohEndpoint>[
    DohEndpoint(
      id: alidnsId,
      name: 'AliDNS',
      url: 'https://dns.alidns.com/dns-query',
      bootstrapIps: <String>['223.5.5.5', '223.6.6.6'],
      isPreset: true,
    ),
    DohEndpoint(
      id: dnspodId,
      name: 'DNSPod (Tencent)',
      url: 'https://doh.pub/dns-query',
      bootstrapIps: <String>['1.12.12.12', '120.53.53.53'],
      isPreset: true,
    ),
    DohEndpoint(
      id: cloudflareId,
      name: 'Cloudflare',
      url: 'https://cloudflare-dns.com/dns-query',
      bootstrapIps: <String>['1.1.1.1', '1.0.0.1'],
      isPreset: true,
    ),
    DohEndpoint(
      id: googleId,
      name: 'Google',
      url: 'https://dns.google/dns-query',
      bootstrapIps: <String>['8.8.8.8', '8.8.4.4'],
      isPreset: true,
    ),
  ];

  /// 默认配置：全局启用 DoH，默认选中 AliDNS，其余预置节点作为自动回退。
  factory DohConfig.defaults() => DohConfig(
    enabled: true,
    selectedId: alidnsId,
    endpoints: defaultPresets,
  );

  final bool enabled;
  final String selectedId;
  final List<DohEndpoint> endpoints;

  /// 当前选中的主节点；若找不到则回落到首个可用节点或默认首个预置节点。
  DohEndpoint get selectedEndpoint {
    for (final endpoint in endpoints) {
      if (endpoint.id == selectedId) return endpoint;
    }
    for (final endpoint in endpoints) {
      if (endpoint.enabled) return endpoint;
    }
    return endpoints.isNotEmpty ? endpoints.first : defaultPresets.first;
  }

  /// 按优先级排序的可用节点列表：当前选中节点优先，其余已启用节点依次作为回退。
  List<DohEndpoint> get orderedActiveEndpoints {
    final ordered = <DohEndpoint>[];
    final seen = <String>{};
    final primary = selectedEndpoint;
    if (primary.enabled) {
      ordered.add(primary);
      seen.add(primary.id);
    }
    for (final endpoint in endpoints) {
      if (endpoint.enabled && seen.add(endpoint.id)) {
        ordered.add(endpoint);
      }
    }
    return List<DohEndpoint>.unmodifiable(ordered);
  }

  DohConfig copyWith({
    bool? enabled,
    String? selectedId,
    List<DohEndpoint>? endpoints,
  }) {
    final nextEndpoints = endpoints ?? this.endpoints;
    final nextSelected = _resolveSelectedId(
      selectedId ?? this.selectedId,
      nextEndpoints,
    );
    return DohConfig(
      enabled: enabled ?? this.enabled,
      selectedId: nextSelected,
      endpoints: nextEndpoints,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'selectedId': selectedId,
    'endpoints': [for (final endpoint in endpoints) endpoint.toJson()],
  };

  /// 从 JSON 还原配置：自动补齐缺失的内置预置节点并修正无效的选中节点。
  static DohConfig fromJson(Object? raw) {
    if (raw is! Map) return DohConfig.defaults();
    final enabled = raw['enabled'] as bool? ?? true;
    final savedSelectedId = (raw['selectedId'] as String? ?? '').trim();

    final presetEnabledStates = <String, bool>{};
    final customEndpoints = <DohEndpoint>[];
    final presetIds = <String>{for (final p in defaultPresets) p.id};
    final seenCustomIds = <String>{};

    final rawList = raw['endpoints'];
    if (rawList is List) {
      for (final item in rawList) {
        final parsed = DohEndpoint.fromJson(item);
        if (parsed == null) continue;
        if (presetIds.contains(parsed.id)) {
          presetEnabledStates[parsed.id] = parsed.enabled;
        } else if (!parsed.isPreset && seenCustomIds.add(parsed.id)) {
          customEndpoints.add(parsed);
        }
      }
    }

    final merged = <DohEndpoint>[
      for (final preset in defaultPresets)
        preset.copyWith(enabled: presetEnabledStates[preset.id] ?? true),
      ...customEndpoints,
    ];

    final resolvedSelectedId = _resolveSelectedId(savedSelectedId, merged);
    return DohConfig(
      enabled: enabled,
      selectedId: resolvedSelectedId,
      endpoints: merged,
    );
  }

  static String _resolveSelectedId(
    String candidateId,
    List<DohEndpoint> endpoints,
  ) {
    if (candidateId.isNotEmpty) {
      for (final endpoint in endpoints) {
        if (endpoint.id == candidateId && endpoint.enabled) {
          return candidateId;
        }
      }
      for (final endpoint in endpoints) {
        if (endpoint.id == candidateId) {
          return candidateId;
        }
      }
    }
    for (final endpoint in endpoints) {
      if (endpoint.isPreset && endpoint.enabled) return endpoint.id;
    }
    for (final endpoint in endpoints) {
      if (endpoint.enabled) return endpoint.id;
    }
    return endpoints.isNotEmpty ? endpoints.first.id : alidnsId;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DohConfig) return false;
    if (enabled != other.enabled ||
        selectedId != other.selectedId ||
        endpoints.length != other.endpoints.length) {
      return false;
    }
    for (var i = 0; i < endpoints.length; i++) {
      if (endpoints[i] != other.endpoints[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(enabled, selectedId, Object.hashAll(endpoints));
}
