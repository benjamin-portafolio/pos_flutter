import '../../sync/projections/supplier_order_layout_projection.dart';

class SaveSupplierOrderLayoutCommand {
  const SaveSupplierOrderLayoutCommand({
    required this.supplierId,
    required this.base,
    required this.variantIds,
  });
  final String supplierId;
  final SupplierOrderLayoutProjection? base;
  final List<String> variantIds;
}
