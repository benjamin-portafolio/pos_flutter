import '../../../../domain/clientes/cliente_search_query.dart';

import '../../../../domain/clientes/cliente_resumen.dart';

/// Pestañas del listado de Gestión de clientes.
enum ClienteResumenTab { todos, conAdeudo }

/// Búsqueda, filtrado y ordenamiento del listado de clientes.
///
/// Lógica pura de presentación: combina la comparación compartida de
/// nombre/teléfono con el filtro y el orden de cada pestaña.
class ClienteResumenQuery {
  /// Aplica la pestaña y la búsqueda a la lista completa de resúmenes.
  ///
  /// - [ClienteResumenTab.todos]: alfabético por nombre.
  /// - [ClienteResumenTab.conAdeudo]: solo saldo negativo, del mayor al menor
  ///   importe adeudado.
  static List<ClienteResumen> apply(
    List<ClienteResumen> clientes, {
    required ClienteResumenTab tab,
    required String search,
  }) {
    final query = ClienteSearchQuery(search);
    final filtered = clientes
        .where((c) => query.matches(nombre: c.nombre, telefono: c.telefono))
        .toList();
    if (tab == ClienteResumenTab.todos) {
      filtered.sort(_porNombre);
      return filtered;
    }
    final deudores = filtered.where((c) => c.saldoMinor.isNegative).toList()
      ..sort(_porAdeudo);
    return deudores;
  }

  static int _porNombre(ClienteResumen a, ClienteResumen b) {
    final byName = ClienteSearchQuery.normalizeName(
      a.nombre,
    ).compareTo(ClienteSearchQuery.normalizeName(b.nombre));
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }

  /// Mayor adeudo primero: los saldos más negativos van al inicio.
  static int _porAdeudo(ClienteResumen a, ClienteResumen b) {
    final bySaldo = a.saldoMinor.compareTo(b.saldoMinor);
    return bySaldo != 0 ? bySaldo : _porNombre(a, b);
  }
}
