/// Local-only identity. Unknown kinds/sources are retained, never guessed.
class HerdrAgentSessionRef {
  const HerdrAgentSessionRef({
    required this.agent,
    required this.kind,
    required this.source,
    required this.value,
  });

  factory HerdrAgentSessionRef.fromJson(Map<String, dynamic> json) =>
      HerdrAgentSessionRef(
        agent: json['agent'] is String ? json['agent'] as String : '',
        kind: json['kind'] is String ? json['kind'] as String : '',
        source: json['source'] is String ? json['source'] as String : '',
        value: json['value'] is String ? json['value'] as String : '',
      );

  final String agent;
  final String kind;
  final String source;
  final String value;

  String get key =>
      [agent, kind, source, value].map((part) => '${part.length}:$part').join();

  bool get isComplete =>
      agent.isNotEmpty &&
      kind.isNotEmpty &&
      source.isNotEmpty &&
      value.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'agent': agent,
    'kind': kind,
    'source': source,
    'value': value,
  };

  @override
  bool operator ==(Object other) =>
      other is HerdrAgentSessionRef &&
      other.agent == agent &&
      other.kind == kind &&
      other.source == source &&
      other.value == value;

  @override
  int get hashCode => Object.hash(agent, kind, source, value);
}
