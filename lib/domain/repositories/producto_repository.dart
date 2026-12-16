import '../ventas/measured_sale_conditions.dart';
import '../articulos/articulo_listado.dart';
import '../articulos/articulo_detalle.dart';
import '../articulos/articulo_vinculado_categoria.dart';
import '../articulos/variante_por_codigo_barras.dart';

abstract interface class ProductoRepository {
  /// Relee las condiciones completas de una variante medida activa.
  /// Null si dejó de estar disponible o cambió a venta por piezas.
  Future<MeasuredSaleConditions?> obtenerCondicionesVentaMedida(
    String variantId,
  );

  /// Coincidencias exactas normalizadas con CodigoBarras, conservando ceros.
  /// Vacío devuelve cero candidatos; una entrada incompatible lanza ArgumentError.
  /// Por defecto solo incluye productos y variantes activos; no presupone unicidad.
  /// Incluir inactivas permite informar su propietario sin habilitar su venta.
  Future<List<VariantePorCodigoBarras>> buscarVariantesPorCodigoBarras(
    String codigo, {
    bool incluirInactivas = false,
  });

  Future<ArticuloDetalle?> obtenerDetalle(String productoId);

  Future<List<ArticuloVinculadoCategoria>> obtenerArticulosPorCategoria(
    String categoriaId,
  );

  /// Proveedores alternativos con OR, combinados con búsqueda y categorías
  /// mediante AND. Incluye el producto completo si una variante activa coincide.
  Stream<List<ArticuloListado>> watchArticulos({
    String busqueda = '',
    Set<String> categoriaIds = const <String>{},
    bool incluirSinCategoria = false,
    Set<String> proveedorIds = const <String>{},
  });

  /// Variantes activas de productos activos. Emite el conteo cada vez que el
  /// catálogo cambia, para badges que solo necesitan el total.
  Stream<int> watchVariantesActivasCount();
}
