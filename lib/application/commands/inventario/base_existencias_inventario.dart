/// Saldo observado al revisar una sustitución absoluta de existencias.
/// El evento del saldo permite detectar ventas incluso si el neto vuelve a cero.
class BaseExistenciasInventario {
  const BaseExistenciasInventario({
    required this.inventoryItemId,
    required this.unitId,
    required this.cantidadAtomic,
    required this.balanceEventId,
  });
  final String inventoryItemId;
  final String unitId;
  final int cantidadAtomic;
  final String balanceEventId;
}
