import 'dart:convert';
import 'dart:typed_data';

import '../../../application/import/articulo_csv_contract.dart';
import '../../../domain/articulos/sale_mode.dart';
import '../../../domain/inventario/dimension_unidad.dart';
import '../../../domain/inventario/inventory_quantity_codec.dart';
import '../../../domain/inventario/unidad_inventario.dart';
import '../drift/app_database.dart';

/// Compone el contrato de columnas del catálogo en CSV.
///
/// El mismo contrato sirve para descargar y para cargar (D3): el archivo de
/// descarga es la plantilla de carga. Formato: BOM UTF-8, delimitador `,` y una
/// línea por variante, con las variantes de un producto juntas.
///
/// Cada fila sale de una lectura de [ProductoListadoRow], que ya trae producto,
/// categoría, variante, unidad de venta, recurso, saldo y unidad de inventario.
/// Aquí no hay SQL: solo la traducción al contrato elegido.
abstract final class ArticuloCatalogCsv {
  /// Coma como delimitador de la plantilla y del catálogo de carga y descarga.
  static const separador = ArticuloCsvContract.separador;

  /// BOM UTF-8: Excel y LibreOffice abren el archivo con acentos correctos sin
  /// pedir nada.
  static const bom = ArticuloCsvContract.bom;

  /// Orden de columnas del contrato. El importador exige coincidencia exacta.
  static const columnas = ArticuloCsvContract.columnasSimplificadas;
  static const columnasAnteriores = ArticuloCsvContract.columnasAnteriores;

  static const _columnasNotas = <String>[
    'columna',
    'obligatoria',
    'valores_permitidos',
    'descripcion',
  ];

  /// Filas que el archivo puede escribir. Un producto sin variante activa no
  /// tiene precio de venta y por lo tanto no produce línea.
  static List<ProductoListadoRow> filasExportables(
    List<ProductoListadoRow> rows,
  ) {
    return rows.where((row) => row.variante != null).toList(growable: false);
  }

  /// Artículos distintos que el archivo escribe, en el orden en que aparecen.
  static Set<String> productosDelArchivo(List<ProductoListadoRow> rows) {
    return {for (final row in filasExportables(rows)) row.producto.id};
  }

  /// Catálogo completo: encabezado y una línea por variante, agrupadas por
  /// producto y en el orden de `sort_order`. No emite líneas en blanco.
  static String catalogo(
    List<ProductoListadoRow> rows, {
    bool incluirIds = true,
  }) {
    final lineas = <String>[
      (incluirIds ? columnas : columnasAnteriores).join(separador),
    ];
    for (final grupo in _agruparPorProducto(filasExportables(rows))) {
      for (final row in grupo) {
        lineas.add(
          _camposExportados(
            row,
            incluirIds: incluirIds,
          ).map(_campo).join(separador),
        );
      }
    }
    return '${lineas.join('\n')}\n';
  }

  /// Contrato de columnas con ejemplos para reemplazar al preparar una carga.
  /// La categoría vacía permite usarlos sin depender del catálogo del equipo.
  static String plantilla({bool incluirIds = true}) {
    final lineas = <String>[
      (incluirIds ? columnas : columnasAnteriores).join(separador),
      for (final campos in _ejemplosPlantilla)
        _camposPlantilla(
          campos,
          incluirIds: incluirIds,
        ).map(_campo).join(separador),
    ];
    return '${lineas.join('\n')}\n';
  }

  /// Filas de ejemplo incluidas en la plantilla, una por variante.
  static int get filasPlantilla => _ejemplosPlantilla.length;

  /// Artículos distintos de ejemplo incluidos en la plantilla.
  static int get productosPlantilla =>
      _ejemplosPlantilla.map((campos) => campos[1]).toSet().length;

  static const _ejemplosPlantilla = <List<String>>[
    [
      '',
      'Ejemplo - Café preparado',
      'unidad',
      '',
      '',
      '25.00',
      '',
      'no',
      '0',
      '',
    ],
    [
      '',
      'Ejemplo - Agua embotellada',
      'unidad',
      '',
      '',
      '18.00',
      '10.00',
      'si',
      '24',
      '000000000001',
    ],
    [
      '',
      'Ejemplo - Camiseta',
      'unidad',
      '',
      'Chica',
      '150.00',
      '90.00',
      'si',
      '10',
      '000000000002',
    ],
    [
      '',
      'Ejemplo - Camiseta',
      'unidad',
      '',
      'Grande',
      '170.00',
      '100.00',
      'si',
      '5',
      '000000000003',
    ],
    [
      '',
      'Ejemplo - Naranja',
      'fraccion',
      'kg',
      '',
      '30.00',
      '18.00',
      'si',
      '2.500',
      '',
    ],
  ];

  /// Notas de columna en un segundo archivo, porque el CSV no admite
  /// comentarios.
  static String notasColumnas({bool incluirIds = true}) {
    final lineas = <String>[_columnasNotas.join(separador)];
    final notasPorNombre = {
      for (final nota in _notas) nota.columna: _notaConIds(nota),
      'product_id': const _NotaColumna(
        columna: 'product_id',
        obligatoria: 'condicional',
        valoresPermitidos: 'ID exportado o vacío',
        descripcion:
            'Conserva ambos IDs exportados para editar. Ambos vacíos crean un producto; el formato anterior de diez columnas solo permite altas. No se identifica por nombre ni barcode. Quitar filas no elimina productos.',
      ),
      'variant_id': const _NotaColumna(
        columna: 'variant_id',
        obligatoria: 'condicional',
        valoresPermitidos: 'ID exportado o vacío',
        descripcion:
            'Debe pertenecer al producto activo. Para actualizar conserva ambos IDs; no repetir variantes. Las variantes omitidas se conservan.',
      ),
      'precio_oferta': const _NotaColumna(
        columna: 'precio_oferta',
        obligatoria: 'no',
        valoresPermitidos: 'decimal positivo con hasta dos decimales',
        descripcion:
            'Oferta <= precio de venta. Vacío retira la oferta. Sin columna de oferta (formatos antiguos) se conserva.',
      ),
      'eliminar_variante': const _NotaColumna(
        columna: 'eliminar_variante',
        obligatoria: 'no',
        valoresPermitidos: 'si; no; vacío',
        descripcion:
            'Retira la variante identificada; si es la última activa, elimina el producto completo. Los datos comerciales de esa fila se ignoran.',
      ),
      'proveedor_actual': const _NotaColumna(
        columna: 'proveedor_actual',
        obligatoria: 'no',
        valoresPermitidos: 'nombre de proveedor existente; RETIRAR; vacío',
        descripcion:
            'Vacío conserva; RETIRAR quita la asignación; nombre establece un proveedor existente como actual y comparte precio_coste con su cotización, creando la relación si falta. Coste vacío usa su cotización existente; sin cotización exige coste. El mismo nombre del actual conserva su identidad; otros nombres repetidos se rechazan. No crea proveedores. Para un nombre literal RETIRAR o que comience con =, antepón =. Configurar requiere variante existente.',
      ),
      'existencias_objetivo': const _NotaColumna(
        columna: 'existencias_objetivo',
        obligatoria: 'no',
        valoresPermitidos: 'cantidad no negativa; RETIRAR; vacío',
        descripcion:
            'Nivel deseado para reposición, en la misma unidad de inventario que existencias (no necesariamente la unidad de venta). Ejemplo: 1.5 para 1.5 kg; cero es válido. No ajusta saldos. Vacío conserva; RETIRAR quita el objetivo. Requiere variante existente con seguimiento directo y unidad válida. Si no hay unidad, el catálogo deja vacío y conserva la configuración dormida.',
      ),
    };
    final notas = incluirIds
        ? [for (final nombre in columnas) notasPorNombre[nombre]!]
        : _notas;
    for (final nota in notas) {
      lineas.add(
        [
          nota.columna,
          nota.obligatoria,
          nota.valoresPermitidos,
          nota.descripcion,
        ].map(_campo).join(separador),
      );
    }
    return '${lineas.join('\n')}\n';
  }

  static _NotaColumna _notaConIds(_NotaColumna nota) => _NotaColumna(
    columna: nota.columna,
    obligatoria: nota.obligatoria,
    valoresPermitidos: nota.valoresPermitidos,
    descripcion: switch (nota.columna) {
      'nombre_articulo' =>
        'Agrupa las altas sin IDs. Con IDs modifica el nombre visible del producto; debe coincidir entre todas sus filas.',
      'categoria' =>
        'Debe existir. Vacío retira la categoría también en actualizaciones.',
      'tipo_venta' =>
        'unidad o fraccion. En existentes debe coincidir con su configuración actual.',
      'unidad_venta' =>
        'g, kg, ml o l para fraccion; vacía para unidad. En existentes no puede cambiar.',
      'seguimiento_existencias' =>
        'si activa y no desactiva. Al activar recupera el recurso anterior o crea uno nuevo; una recuperación ambigua requiere usar el editor. La cantidad de existencias se aplica si se indica y el seguimiento queda activo.',
      'precio_coste' =>
        'Coste estándar de la variante. Al indicar proveedor_actual se comparte con su cotización, creando la relación si falta. Si el coste está vacío usa la cotización existente del proveedor indicado; sin proveedor indicado, vacío significa coste desconocido.',
      'existencias' =>
        'En altas es obligatoria con seguimiento. Al actualizar con seguimiento, una cantidad establece el saldo físico en la unidad de inventario mediante ajuste por diferencia; cero vacía el saldo y vacío conserva. Al activar seguimiento también aplica la cantidad indicada. Si el saldo cambia tras revisar, exige revisar de nuevo. Sin seguimiento no modifica saldos.',
      'codigo_barras' =>
        'Texto de hasta 32 dígitos; conserva ceros iniciales. si en altas y actualizaciones: '
            'asigna un código por variante después de confirmar. Revisar o cancelar antes '
            'de confirmar no consume códigos; fallar al guardar no los devuelve. '
            'Vacío retira el código en actualizaciones.',
      _ => nota.descripcion,
    },
  );

  /// Bytes del archivo: BOM UTF-8 y el texto del CSV.
  static Uint8List bytes(String csv) {
    return Uint8List.fromList(utf8.encode('$bom$csv'));
  }

  /// Las variantes de un producto quedan juntas y en el orden de `sort_order`,
  /// que es el mismo orden que usa el listado en pantalla.
  static List<List<ProductoListadoRow>> _agruparPorProducto(
    List<ProductoListadoRow> rows,
  ) {
    final grupos = <String, List<ProductoListadoRow>>{};
    for (final row in rows) {
      grupos
          .putIfAbsent(row.producto.id, () => <ProductoListadoRow>[])
          .add(row);
    }
    for (final grupo in grupos.values) {
      grupo.sort((left, right) {
        final porOrden = left.variante!.sortOrder.compareTo(
          right.variante!.sortOrder,
        );
        if (porOrden != 0) return porOrden;
        return left.variante!.id.compareTo(right.variante!.id);
      });
    }
    return grupos.values.toList(growable: false);
  }

  static List<String> _campos(ProductoListadoRow row) {
    final producto = row.producto;
    final variante = row.variante!;
    final porFraccion =
        SaleMode.fromCode(producto.saleMode) == SaleMode.measured;

    return <String>[
      row.categoria?.name ?? '',
      producto.name,
      porFraccion ? 'fraccion' : 'unidad',
      porFraccion ? (row.unidadVenta?.code ?? '') : '',
      variante.name ?? '',
      _importe(variante.salePriceMinor),
      variante.standardCostMinor == null
          ? ''
          : _importe(variante.standardCostMinor!),
      variante.inventoryItemId == null ? 'no' : 'si',
      _existencias(row),
      variante.barcode ?? '',
    ];
  }

  static List<String> _camposPlantilla(
    List<String> campos, {
    required bool incluirIds,
  }) {
    if (!incluirIds) return campos;
    return [
      '',
      '',
      ...campos.take(6),
      '',
      campos[6],
      campos[7],
      campos[8],
      '',
      campos[9],
      '',
      '',
    ];
  }

  static List<String> _camposExportados(
    ProductoListadoRow row, {
    required bool incluirIds,
  }) {
    final campos = _campos(row);
    if (!incluirIds) return campos;
    final nombre = row.proveedorActual?.name ?? '';
    final nombreLiteral =
        nombre.toUpperCase() == 'RETIRAR' || nombre.startsWith('=')
        ? '=$nombre'
        : nombre;
    final objetivo = row.variante!.targetStockAtomic;
    return [
      row.producto.id,
      row.variante!.id,
      ...campos.take(6),
      row.variante!.offerPriceMinor == null
          ? ''
          : _importe(row.variante!.offerPriceMinor!),
      campos[6],
      campos[7],
      campos[8],
      objetivo == null || row.unidadInventario == null
          ? ''
          : const InventoryQuantityCodec().formatAtomic(
              objetivo,
              _unidad(row.unidadInventario!),
            ),
      campos[9],
      nombreLiteral,
      '',
    ];
  }

  /// El saldo se escribe en la unidad del recurso, con los decimales que la
  /// unidad admite, y no en átomos: el archivo guarda magnitudes decimales.
  static String _existencias(ProductoListadoRow row) {
    final recurso = row.inventario;
    if (recurso == null) return '0';
    final unidad = row.unidadInventario;
    if (unidad == null) {
      throw StateError(
        'El recurso de inventario ${recurso.name} no tiene unidad predeterminada.',
      );
    }
    return const InventoryQuantityCodec().formatAtomic(
      row.saldo?.quantityOnHandAtomic ?? 0,
      _unidad(unidad),
    );
  }

  static String _importe(int minor) {
    final negativo = minor < 0;
    final magnitud = negativo ? -minor : minor;
    final centavos = (magnitud % 100).toString().padLeft(2, '0');
    return '${negativo ? '-' : ''}${magnitud ~/ 100}.$centavos';
  }

  /// Entrecomilla solo lo que rompería la separación: el delimitador, las
  /// comillas y los saltos de línea.
  static String _campo(String valor) {
    final necesitaComillas =
        valor.contains(separador) ||
        valor.contains('"') ||
        valor.contains('\n') ||
        valor.contains('\r');
    if (!necesitaComillas) return valor;
    return '"${valor.replaceAll('"', '""')}"';
  }

  static UnidadInventario _unidad(UnitRow fila) => UnidadInventario(
    id: fila.unitId,
    code: fila.code,
    nombre: fila.name,
    simbolo: fila.symbol,
    dimension: DimensionUnidad.fromCode(fila.dimension),
    factorAtomico: fila.atomicFactor,
    maximosDecimales: fila.maxFractionDigits,
    activa: fila.active,
  );
}

/// Nota de una columna del contrato, para el archivo `catalogo_columnas.csv`.
class _NotaColumna {
  const _NotaColumna({
    required this.columna,
    required this.obligatoria,
    required this.valoresPermitidos,
    required this.descripcion,
  });

  final String columna;
  final String obligatoria;
  final String valoresPermitidos;
  final String descripcion;
}

const _notas = <_NotaColumna>[
  _NotaColumna(
    columna: 'categoria',
    obligatoria: 'no',
    valoresPermitidos: 'nombre de una categoría existente',
    descripcion:
        'Vacío significa Sin categoría. La categoría debe existir: no se crean categorías al importar.',
  ),
  _NotaColumna(
    columna: 'nombre_articulo',
    obligatoria: 'si',
    valoresPermitidos: 'texto de 1 a 160 caracteres',
    descripcion:
        'Agrupa las filas del mismo producto. No puede repetirse en el archivo ni existir ya en el catálogo.',
  ),
  _NotaColumna(
    columna: 'tipo_venta',
    obligatoria: 'no',
    valoresPermitidos: 'unidad; fraccion',
    descripcion: 'Si se omite vale unidad.',
  ),
  _NotaColumna(
    columna: 'unidad_venta',
    obligatoria: 'condicional',
    valoresPermitidos: 'g; kg; ml; l',
    descripcion:
        'Obligatoria si tipo_venta es fraccion. Vacía si tipo_venta es unidad.',
  ),
  _NotaColumna(
    columna: 'nombre_variante',
    obligatoria: 'condicional',
    valoresPermitidos: 'texto de 1 a 160 caracteres',
    descripcion:
        'Obligatorio si el producto tiene más de una variante, y único dentro del producto.',
  ),
  _NotaColumna(
    columna: 'precio_venta',
    obligatoria: 'si',
    valoresPermitidos: 'decimal mayor que 0',
    descripcion: 'Importe exacto con hasta dos decimales; no se redondea.',
  ),
  _NotaColumna(
    columna: 'precio_coste',
    obligatoria: 'no',
    valoresPermitidos: 'decimal mayor o igual que 0',
    descripcion: 'Vacío significa costo desconocido, no costo cero.',
  ),
  _NotaColumna(
    columna: 'seguimiento_existencias',
    obligatoria: 'no',
    valoresPermitidos: 'si; no',
    descripcion: 'Si se omite vale no.',
  ),
  _NotaColumna(
    columna: 'existencias',
    obligatoria: 'condicional',
    valoresPermitidos: 'decimal mayor o igual que 0',
    descripcion:
        'Obligatoria si seguimiento_existencias es si, y 0 es un valor válido.',
  ),
  _NotaColumna(
    columna: 'codigo_barras',
    obligatoria: 'no',
    valoresPermitidos: 'de 1 a 32 dígitos o si para generar',
    descripcion:
        'Opcional. si asigna un código por variante nueva o existente después de confirmar; '
        'no se admite al eliminar. Revisar o cancelar antes de confirmar '
        'no consume códigos. Si falla el guardado, los consumidos no se devuelven.',
  ),
];
