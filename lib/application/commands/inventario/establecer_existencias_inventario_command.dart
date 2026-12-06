import 'base_existencias_inventario.dart';

/// Saldo deseado contra la base mostrada; se persiste como ajuste por diferencia.
class EstablecerExistenciasInventarioCommand {
  const EstablecerExistenciasInventarioCommand({
    required this.base,
    required this.cantidadAtomic,
  });
  final BaseExistenciasInventario base;
  final int cantidadAtomic;
}
