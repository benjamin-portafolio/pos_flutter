import '../../../../application/sync/payloads/sale_item_snapshot.dart';
import '../../../../domain/ventas/sale_draft_item.dart';

/// Adaptador completo de la lectura persistida; conserva ausencia/null y evidencia.
class SaleDraftSnapshot {
  static SaleItemSnapshot fromItem(SaleDraftItem item) => SaleItemSnapshot(
    variantId: item.variantId,
    priceSnapshotVersion: item.priceSnapshotVersion,
    manualPriceMetadata: item.manualPriceMetadata,
    consumptionConfigurationKeyPresent: item.consumptionConfigurationKeyPresent,
    normalPriceMinorSnapshot: item.normalPriceMinorSnapshot,
    offerPriceMinorSnapshot: item.offerPriceMinorSnapshot,
    effectivePriceSource: item.effectivePriceSource,
    priceSelection: item.priceSelection,
    priceConfigurationEventId: item.priceConfigurationEventId,
    consumptionConfigurationKey: item.consumptionConfigurationKey,
    productName: item.productName,
    variantName: item.variantName,
    saleMode: item.quantity == null ? 'measured' : 'unit',
    quantity: item.quantity,
    measuredQuantityAtomic: item.measuredQuantityAtomic,
    unitPriceMinor: item.unitPriceMinor,
    standardCostMinor: item.standardCostMinor,
    priceReferenceQuantityAtomic: item.priceReferenceQuantityAtomic,
    unitCode: item.unitCode,
    unitSymbol: item.unitSymbol,
    unitAtomicFactor: item.unitAtomicFactor,
  );
}
