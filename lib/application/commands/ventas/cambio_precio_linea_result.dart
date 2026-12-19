/// Resultado original recuperable desde el evento aplicado; no-op no es durable.
class CambioPrecioLineaResult {
  const CambioPrecioLineaResult({
    required this.applied,
    required this.operationId,
    required this.version,
    required this.totalMinor,
    required this.pricingContractVersion,
  });
  final bool applied;
  final String operationId;
  final int version, totalMinor, pricingContractVersion;
  Map<String, Object?> toJson() => {
    'status': applied ? 'applied' : 'no_op',
    'operation_id': operationId,
    'event_id': applied ? operationId : null,
    'version': version,
    'total_minor': totalMinor,
    'pricing_contract_version': pricingContractVersion,
  };
}
