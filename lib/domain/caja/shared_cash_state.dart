/// Evidence of participation and immutable physical counts for a shared drawer.
class SharedCashState {
  SharedCashState({
    required this.name,
    required this.members,
    required this.finishes,
    required this.proposals,
    this.finalEventId,
    this.selectedProposalId,
    this.exceptionReason,
    this.missingDevices = const [],
  });
  final String name;
  final Map<String, String> members;
  final Map<String, Map<String, Object?>> finishes, proposals;
  String? finalEventId, selectedProposalId, exceptionReason;
  List<String> missingDevices;
  bool get isClosing => proposals.isNotEmpty;
  bool get isFinal => finalEventId != null;
  List<String> get unconfirmed =>
      members.keys.where((d) => !finishes.containsKey(d)).toList()..sort();
  bool canRecord(String device) =>
      members.containsKey(device) &&
      !finishes.containsKey(device) &&
      !isClosing &&
      !isFinal;
  factory SharedCashState.initial(String name, String device, String eventId) =>
      SharedCashState(
        name: name,
        members: {device: eventId},
        finishes: {},
        proposals: {},
      );
  factory SharedCashState.fromJson(Map<String, Object?> p) => SharedCashState(
    name: p['name'] as String,
    members: Map<String, String>.from(p['members'] as Map),
    finishes: {
      for (final e in (p['finishes'] as Map).entries)
        e.key as String: Map<String, Object?>.from(e.value as Map),
    },
    proposals: {
      for (final e in (p['proposals'] as Map).entries)
        e.key as String: Map<String, Object?>.from(e.value as Map),
    },
    finalEventId: p['final_event_id'] as String?,
    selectedProposalId: p['selected_proposal_id'] as String?,
    exceptionReason: p['exception_reason'] as String?,
    missingDevices: List<String>.from(p['missing_devices'] as List? ?? []),
  );
  Map<String, Object?> toJson() => {
    'name': name,
    'members': members,
    'finishes': finishes,
    'proposals': proposals,
    'final_event_id': finalEventId,
    'selected_proposal_id': selectedProposalId,
    'exception_reason': exceptionReason,
    'missing_devices': missingDevices,
  };
}
