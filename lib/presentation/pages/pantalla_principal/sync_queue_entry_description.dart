import 'dart:convert';

import '../../../application/sync/models/sync_queue_entry.dart';
import '../../../application/sync/payloads/abono_cliente_registrado_payload.dart';
import '../../../application/sync/payloads/caja_abierta_payload.dart';
import '../../../application/sync/payloads/caja_cerrada_payload.dart';
import '../../../application/sync/payloads/caja_compartida_actualizada_payload.dart';
import '../../../application/sync/payloads/categoria_actualizada_payload.dart';
import '../../../application/sync/payloads/categoria_creada_payload.dart';
import '../../../application/sync/payloads/categoria_eliminada_payload.dart';
import '../../../application/sync/payloads/categoria_financiera_creada_payload.dart';
import '../../../application/sync/payloads/categoria_movida_payload.dart';
import '../../../application/sync/payloads/cliente_actualizado_payload.dart';
import '../../../application/sync/payloads/cliente_creado_payload.dart';
import '../../../application/sync/payloads/cotizacion_guardada_payload.dart';
import '../../../application/sync/payloads/cotizacion_recuperada_payload.dart';
import '../../../application/sync/payloads/devolucion_venta_registrada_payload.dart';
import '../../../application/sync/payloads/espacio_creado_payload.dart';
import '../../../application/sync/payloads/movimiento_financiero_registrado_payload.dart';
import '../../../application/sync/payloads/movimiento_inventario_registrado_payload.dart';
import '../../../application/sync/payloads/operacion_venta_conciliada_payload.dart';
import '../../../application/sync/payloads/producto_actualizado_borrador_payload.dart';
import '../../../application/sync/payloads/producto_actualizado_payload.dart';
import '../../../application/sync/payloads/producto_agregado_borrador_payload.dart';
import '../../../application/sync/payloads/producto_creado_payload.dart';
import '../../../application/sync/payloads/producto_eliminado_borrador_payload.dart';
import '../../../application/sync/payloads/proveedor_actualizado_payload.dart';
import '../../../application/sync/payloads/proveedor_creado_payload.dart';
import '../../../application/sync/payloads/recurso_inventario_actualizado_payload.dart';
import '../../../application/sync/payloads/recurso_inventario_creado_payload.dart';
import '../../../application/sync/payloads/recurso_inventario_descartado_payload.dart';
import '../../../application/sync/payloads/recurso_inventario_eliminado_payload.dart';
import '../../../application/sync/payloads/saldo_cuenta_inicial_declarado_payload.dart';
import '../../../application/sync/payloads/supplier_order_cancelled_payload.dart';
import '../../../application/sync/payloads/supplier_order_closed_payload.dart';
import '../../../application/sync/payloads/supplier_order_confirmed_payload.dart';
import '../../../application/sync/payloads/supplier_order_draft_saved_payload.dart';
import '../../../application/sync/payloads/supplier_order_layout_saved_payload.dart';
import '../../../application/sync/payloads/supplier_receipt_confirmed_payload.dart';
import '../../../application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import '../../../application/sync/payloads/venta_anulada_payload.dart';
import '../../../application/sync/payloads/venta_borrador_limpiada_payload.dart';
import '../../../application/sync/payloads/venta_confirmada_payload.dart';
import '../caja/cash_money.dart';
import '../../../domain/inventario/inventory_quantity_codec.dart';
import '../../../application/sync/payloads/supplier_order_line.dart';
import '../gestion_inventario/pedidos/supplier_order_forms.dart' show lineUnit;

/// Descripción de negocio de una fila; los datos técnicos quedan al desplegarla.
class SyncQueueEntryDescription {
  const SyncQueueEntryDescription({required this.title, required this.details});
  final String title;
  final String details;

  static const _actions = <String, String>{
    AbonoClienteRegistradoPayload.eventType: 'Registrar abono de cliente',
    CajaAbiertaPayload.eventType: 'Abrir caja',
    CajaCerradaPayload.eventType: 'Cerrar caja',
    CajaCompartidaActualizadaPayload.eventType: 'Actualizar caja compartida',
    CategoriaActualizadaPayload.eventType: 'Actualizar categoría',
    CategoriaCreadaPayload.eventType: 'Crear categoría',
    CategoriaEliminadaPayload.eventType: 'Eliminar categoría',
    CategoriaFinancieraCreadaPayload.eventType: 'Crear categoría financiera',
    CategoriaMovidaPayload.eventType: 'Reordenar categoría',
    ClienteActualizadoPayload.eventType: 'Actualizar cliente',
    ClienteCreadoPayload.eventType: 'Crear cliente',
    CotizacionGuardadaPayload.eventType: 'Guardar cotización',
    CotizacionRecuperadaPayload.eventType: 'Recuperar cotización',
    DevolucionVentaRegistradaPayload.eventType: 'Registrar devolución de venta',
    EspacioCreadoPayload.eventType: 'Crear espacio',
    MovimientoFinancieroRegistradoPayload.eventType:
        'Registrar movimiento financiero',
    MovimientoInventarioRegistradoPayload.eventType:
        'Registrar movimiento de inventario',
    OperacionVentaConciliadaPayload.eventType: 'Conciliar operación de venta',
    ProductoActualizadoBorradorPayload.eventType:
        'Actualizar producto en venta en preparación',
    ProductoActualizadoPayload.eventType: 'Actualizar producto',
    ProductoAgregadoBorradorPayload.eventType:
        'Agregar producto a venta en preparación',
    ProductoCreadoPayload.eventType: 'Crear producto',
    ProductoEliminadoBorradorPayload.eventType:
        'Retirar producto de venta en preparación',
    ProveedorActualizadoPayload.eventType: 'Actualizar proveedor',
    ProveedorCreadoPayload.eventType: 'Crear proveedor',
    RecursoInventarioActualizadoPayload.eventType:
        'Actualizar recurso de inventario',
    RecursoInventarioCreadoPayload.eventType: 'Crear recurso de inventario',
    RecursoInventarioDescartadoPayload.eventType:
        'Descartar recurso de inventario',
    RecursoInventarioEliminadoPayload.eventType:
        'Eliminar recurso de inventario',
    SaldoCuentaInicialDeclaradoPayload.eventType:
        'Declarar saldo inicial de cuenta',
    SupplierOrderCancelledPayload.eventType: 'Cancelar pedido',
    SupplierOrderClosedPayload.eventType: 'Cerrar faltantes del pedido',
    SupplierOrderConfirmedPayload.eventType: 'Confirmar pedido',
    SupplierOrderDraftSavedPayload.eventType: 'Guardar borrador de pedido',
    SupplierOrderLayoutSavedPayload.eventType:
        'Reordenar productos del proveedor',
    SupplierReceiptConfirmedPayload.eventType: 'Confirmar recepción del pedido',
    TarifaVentaBorradorCambiadaPayload.eventType:
        'Cambiar tarifa de venta en preparación',
    VentaAnuladaPayload.eventType: 'Anular venta',
    VentaBorradorLimpiadaPayload.eventType: 'Vaciar venta en preparación',
    VentaConfirmadaPayload.eventType: 'Confirmar venta',
  };

  static String _action(String eventType) =>
      _actions[eventType] ?? 'Cambio de registro';

  static String _entity(String aggregateType) => switch (aggregateType) {
    SupplierOrderDraftSavedPayload.aggregateType => 'Pedido',
    SupplierOrderLayoutSavedPayload.aggregateType => 'Orden de productos',
    VentaConfirmadaPayload.aggregateType => 'Venta',
    ProductoAgregadoBorradorPayload.aggregateType => 'Venta en preparación',
    ProductoCreadoPayload.aggregateType => 'Producto',
    CategoriaCreadaPayload.aggregateType => 'Categoría',
    CategoriaFinancieraCreadaPayload.aggregateType => 'Categoría financiera',
    EspacioCreadoPayload.aggregateType => 'Espacio',
    ClienteCreadoPayload.aggregateType => 'Cliente',
    ProveedorCreadoPayload.aggregateType => 'Proveedor',
    CotizacionGuardadaPayload.aggregateType => 'Cotización',
    CajaAbiertaPayload.aggregateType => 'Caja',
    MovimientoFinancieroRegistradoPayload.aggregateType =>
      'Movimiento financiero',
    RecursoInventarioCreadoPayload.aggregateType => 'Recurso de inventario',
    AbonoClienteRegistradoPayload.aggregateType => 'Abono',
    SaldoCuentaInicialDeclaradoPayload.aggregateType =>
      'Saldo inicial de cuenta',
    _ => 'Registro',
  };

  static SyncQueueEntryDescription fromEntry(SyncQueueEntry entry) {
    final reference = '${_entity(entry.aggregateType)} ${entry.aggregateId}';
    var title = _action(entry.eventType);
    final details = <String>[reference];
    try {
      final json = jsonDecode(entry.payloadJson) as Map<String, Object?>;
      switch (entry.eventType) {
        case SupplierOrderDraftSavedPayload.eventType:
        case SupplierOrderConfirmedPayload.eventType:
        case SupplierOrderCancelledPayload.eventType:
        case SupplierOrderClosedPayload.eventType:
        case SupplierReceiptConfirmedPayload.eventType:
          // El documento se resuelve contra el antecedente exacto en la bitácora.
          final document = entry.supplierOrderDocument;
          if (document != null) {
            title += ' a «${document.supplierNameSnapshot}»';
            details.add(
              '${document.items.length} partidas · Total del pedido: ${_money(document.totalMinor, document.currency)}',
            );
            details.add(
              'Productos del pedido: ${_products(document.items.map(_orderLine))}',
            );
            if (document.notes case final notes?) details.add('Notas: $notes');
          } else {
            details.add(
              'Datos del pedido no disponibles en el historial local.',
            );
          }
          if (entry.eventType == SupplierReceiptConfirmedPayload.eventType) {
            final p = SupplierReceiptConfirmedPayload.fromJson(json);
            details.add(
              'Recepción ${p.receiptId} · ${p.items.length} partidas recibidas · ${_money(p.totalMinor, document?.currency)}',
            );
          }
        case SupplierOrderLayoutSavedPayload.eventType:
          final p = SupplierOrderLayoutSavedPayload.fromJson(json);
          details.add(
            'Proveedor ${p.supplierId} · ${p.after.length} productos ordenados',
          );
        case CategoriaCreadaPayload.eventType:
          title += ' «${CategoriaCreadaPayload.fromJson(json).nombre}»';
        case CategoriaActualizadaPayload.eventType:
          final p = CategoriaActualizadaPayload.fromJson(json);
          if (p.nombreNuevo case final name?) title += ' «$name»';
          if (p.cambiaNombre) {
            details.add('Nombre: ${p.nombreAnterior} → ${p.nombreNuevo}');
          }
          if (p.cambiaColor) details.add('Cambio de color');
        case CategoriaEliminadaPayload.eventType:
          final p = CategoriaEliminadaPayload.fromJson(json);
          title += ' «${p.categoriaEliminada.nombre}»';
        case CategoriaMovidaPayload.eventType:
          final p = CategoriaMovidaPayload.fromJson(json);
          details.add('Posición: ${p.ordenAnterior + 1} → ${p.ordenNuevo + 1}');
        case CategoriaFinancieraCreadaPayload.eventType:
          title += ' «${CategoriaFinancieraCreadaPayload.fromJson(json).name}»';
        case EspacioCreadoPayload.eventType:
          final p = EspacioCreadoPayload.fromJson(json);
          title += ' «${p.nombre}»';
          if (p.identificacion case final id?) {
            details.add('Identificación: $id');
          }
        case ProductoCreadoPayload.eventType:
          final p = ProductoCreadoPayload.fromJson(json);
          title += ' «${p.nombre}»';
          details.add(
            'Variantes: ${_products(p.variantes.map((v) => v.nombre ?? 'Principal'))}',
          );
        case ProductoActualizadoPayload.eventType:
          final p = ProductoActualizadoPayload.fromJson(json);
          title =
              '${p.deleteProduct ? 'Eliminar' : 'Actualizar'} producto «${p.after.nombre}»';
          if (p.before.nombre != p.after.nombre) {
            details.add('Nombre: ${p.before.nombre} → ${p.after.nombre}');
          }
          details.add(
            'Variantes: ${_products(p.after.variantes.map((v) => v.nombre ?? 'Principal'))}',
          );
        case ProveedorCreadoPayload.eventType:
          title += ' «${ProveedorCreadoPayload.fromJson(json).name}»';
        case ProveedorActualizadoPayload.eventType:
          final p = ProveedorActualizadoPayload.fromJson(json);
          title += ' «${p.after.name}»';
          if (p.before.name != p.after.name) {
            details.add('Nombre: ${p.before.name} → ${p.after.name}');
          }
        case ClienteCreadoPayload.eventType:
          title += ' «${ClienteCreadoPayload.fromJson(json).nombre}»';
        case ClienteActualizadoPayload.eventType:
          final p = ClienteActualizadoPayload.fromJson(json);
          title += ' «${p.after.nombre}»';
          if (p.before.nombre != p.after.nombre) {
            details.add('Nombre: ${p.before.nombre} → ${p.after.nombre}');
          }
        case VentaConfirmadaPayload.eventType:
          final p = VentaConfirmadaPayload.fromJson(json);
          details.add(
            '${p.lines.length} partidas · ${_money(p.totalMinor, p.currency)} · ${_method(p.paymentMethod)}',
          );
          if (p.clienteNombre case final name?) details.add('Cliente: $name');
          details.add(
            'Productos: ${_products(p.lines.map((l) => l.snapshot.productName))}',
          );
        case VentaAnuladaPayload.eventType:
          final p = VentaAnuladaPayload.fromJson(json).adjustment;
          details.add(
            'Venta ${p.saleId} · ${_money(p.totalMinor, p.currency)}',
          );
          details.add('Motivo: ${p.reason}');
        case DevolucionVentaRegistradaPayload.eventType:
          final p = DevolucionVentaRegistradaPayload.fromJson(json).adjustment;
          details.add(
            'Venta ${p.saleId} · ${_money(p.totalMinor, p.currency)}',
          );
          details.add('Motivo: ${p.reason}');
        case OperacionVentaConciliadaPayload.eventType:
          final p = OperacionVentaConciliadaPayload.fromJson(json);
          details.add('Venta ${p.saleId} · Motivo: ${p.reason}');
        case AbonoClienteRegistradoPayload.eventType:
          final p = AbonoClienteRegistradoPayload.fromJson(json);
          details.add(
            'Cliente ${p.clienteId} · ${_money(p.amountMinor, 'MXN')} · ${_method(p.method)}',
          );
          if (p.reference case final ref?) details.add('Referencia: $ref');
        case MovimientoFinancieroRegistradoPayload.eventType:
          final p = MovimientoFinancieroRegistradoPayload.fromJson(json);
          title =
              'Registrar ${p.direction.label.toLowerCase()} · «${p.categoryNameSnapshot}»';
          details.add(
            '${_money(p.amountMinor, p.currency)} · ${_method(p.method)}',
          );
          if (p.notes case final notes?) details.add('Notas: $notes');
          if (p.reference case final ref?) details.add('Referencia: $ref');
        case SaldoCuentaInicialDeclaradoPayload.eventType:
          final p = SaldoCuentaInicialDeclaradoPayload.fromJson(json);
          details.add('Saldo: ${_money(p.amountMinor, 'MXN')}');
        case CajaAbiertaPayload.eventType:
          final p = CajaAbiertaPayload.fromJson(json);
          if (p.sharedName case final name?) title += ' «$name»';
          details.add('Fondo inicial: ${_money(p.openingMinor, 'MXN')}');
        case CajaCerradaPayload.eventType:
          final p = CajaCerradaPayload.fromJson(json);
          details.add('Efectivo contado: ${_money(p.countedMinor, 'MXN')}');
          if (p.notes case final notes?) details.add('Notas: $notes');
        case CajaCompartidaActualizadaPayload.eventType:
          final p = CajaCompartidaActualizadaPayload.fromJson(json);
          details.add(switch (p.action) {
            'subscribe' => 'Suscribir terminal',
            'finish' => 'Finalizar participación',
            'propose' => 'Proponer corte',
            'reconcile' => 'Conciliar corte',
            'exception' => 'Cierre excepcional',
            _ => 'Actualizar participación',
          });
        case RecursoInventarioCreadoPayload.eventType:
          title += ' «${RecursoInventarioCreadoPayload.fromJson(json).name}»';
        case RecursoInventarioActualizadoPayload.eventType:
          final p = RecursoInventarioActualizadoPayload.fromJson(json);
          title += ' «${p.nextName}»';
          details.add('Nombre: ${p.previousName} → ${p.nextName}');
        case MovimientoInventarioRegistradoPayload.eventType:
          final p = MovimientoInventarioRegistradoPayload.fromJson(json);
          if (p.movement.reason case final reason?) {
            details.add('Motivo: $reason');
          }
        case ProductoAgregadoBorradorPayload.eventType:
          final p = ProductoAgregadoBorradorPayload.fromJson(json);
          title += ' · «${p.item.productName}»';
          details.add(
            'Importe de la línea: ${_money(p.item.totalMinor, 'MXN')}',
          );
        case ProductoActualizadoBorradorPayload.eventType:
          final p = ProductoActualizadoBorradorPayload.fromJson(json);
          title += ' · «${p.item.productName}»';
          details.add(
            'Importe de la línea: ${_money(p.item.totalMinor, 'MXN')}',
          );
        case ProductoEliminadoBorradorPayload.eventType:
          final p = ProductoEliminadoBorradorPayload.fromJson(json);
          details.add('Línea ${p.saleItemId}');
        case CotizacionGuardadaPayload.eventType:
          final p = CotizacionGuardadaPayload.fromJson(json);
          details.add(
            '${p.lines.length} partidas · Venta de origen ${p.sourceSaleId}',
          );
        case CotizacionRecuperadaPayload.eventType:
          final p = CotizacionRecuperadaPayload.fromJson(json);
          details.add(
            'Venta de destino ${p.saleId} · ${p.lines.length} partidas',
          );
        case TarifaVentaBorradorCambiadaPayload.eventType:
          final p = TarifaVentaBorradorCambiadaPayload.fromJson(json);
          details.add(
            'Tarifa: ${p.pricingMode == 'offer' ? 'Oferta' : 'Normal'} · Total: ${_money(p.totalMinor, 'MXN')}',
          );
      }
    } catch (_) {
      details.add(
        'Contenido incompleto o incompatible; consulta los detalles técnicos.',
      );
    }
    return SyncQueueEntryDescription(title: title, details: details.join('\n'));
  }

  static String _orderLine(SupplierOrderLine line) {
    final quantity = const InventoryQuantityCodec().formatAtomic(
      line.quantityAtomic,
      lineUnit(line),
    );
    return '$quantity ${line.unitSymbolSnapshot} ${line.productNameSnapshot}${line.variantNameSnapshot == null ? '' : ' (${line.variantNameSnapshot})'}';
  }

  static String _money(int? minor, String? currency) => minor == null
      ? 'Sin importe'
      : '${cashMoney(BigInt.from(minor))}${currency == null ? '' : ' $currency'}';

  static String _products(Iterable<String> names) {
    final values = names.toList();
    if (values.isEmpty) return 'Sin partidas';
    return '${values.take(3).join(', ')}${values.length > 3 ? ' y ${values.length - 3} más' : ''}';
  }

  static String _method(String method) => switch (method) {
    'cash' => 'Efectivo',
    'transfer' => 'Transferencia',
    'credit' => 'Crédito',
    _ => 'Otro método',
  };
}
