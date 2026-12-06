import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/import/articulo_catalog_import_service.dart';
import 'package:pos_flutter/application/import/articulo_import_eliminacion.dart';
import 'package:pos_flutter/application/import/articulo_import_producto_local.dart';
import 'package:pos_flutter/application/import/articulo_import_variante_local.dart';
import 'package:pos_flutter/application/import/articulo_import_actualizacion.dart';
import 'package:pos_flutter/application/import/articulo_import_variante_cambio.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_replenishment_patch.dart';
import 'package:pos_flutter/domain/articulos/sale_mode.dart';
import 'package:pos_flutter/domain/inventario/unidad_inventario.dart';
import 'package:pos_flutter/domain/inventario/dimension_unidad.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/carga_masiva/bulk_import_review.dart';

void main() {
  testWidgets(
    'revisión muestra seguimiento, objetivo con unidad y precio compartido del proveedor',
    (tester) async {
      const supplier = 'a1000000-0000-4000-8000-000000000001';
      const unit = UnidadInventario(
        id: 'kg',
        code: 'kg',
        nombre: 'Kilogramo',
        simbolo: 'kg',
        dimension: DimensionUnidad.mass,
        factorAtomico: 1000,
        maximosDecimales: 3,
        activa: true,
      );
      final report = ArticuloImportReporte(
        productosConCambios: [
          ArticuloImportActualizacion(
            actual: const ArticuloImportProductoLocal(
              id: 'P',
              activo: true,
              nombre: 'Arroz',
              modoVenta: SaleMode.unit,
              variantes: [
                ArticuloImportVarianteLocal(
                  id: 'V',
                  productId: 'P',
                  activa: true,
                  sortOrder: 0,
                  precioVentaMinor: 1000,
                  precioCosteMinor: 500,
                  seguimientoExistencias: false,
                ),
              ],
            ),
            nombre: 'Arroz',
            categoriaId: null,
            variantes: [
              ArticuloImportVarianteCambio(
                id: 'V',
                linea: 2,
                precioVentaMinor: 1000,
                precioCosteMinor: 500,
                seguimiento: true,
                unidadInventario: unit,
                actualizarProveedorActual: true,
                existenciasAtomic: 1000,
                replenishment: SupplierReplenishmentPatch.values(
                  supplierId: supplier,
                  targetAtomic: 4125,
                ),
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BulkImportReview(reporte: report),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Arroz'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Precio del proveedor actual'),
        findsOneWidget,
      );
      expect(find.textContaining('Propuesta: 4.125 kg'), findsOneWidget);
      expect(find.textContaining('Seguimiento directo'), findsOneWidget);
      expect(
        find.textContaining('Existencias\nActual: 0 kg\nPropuesta: 1 kg'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'muestra producto completo y variantes a eliminar antes de confirmar',
    (tester) async {
      final report = ArticuloImportReporte(
        eliminaciones: [
          ArticuloImportEliminacion(
            lineas: const [2],
            actual: ArticuloImportProductoLocal(
              id: 'P',
              activo: true,
              nombre: 'Camiseta',
              modoVenta: SaleMode.unit,
              variantes: [
                for (final nombre in ['Chica', 'Grande'])
                  ArticuloImportVarianteLocal(
                    id: nombre,
                    productId: 'P',
                    activa: true,
                    sortOrder: 0,
                    nombre: nombre,
                    precioVentaMinor: 2500,
                    seguimientoExistencias: false,
                  ),
              ],
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BulkImportReview(reporte: report, mostrarSeleccion: false),
            ),
          ),
        ),
      );
      expect(
        find.textContaining('Eliminaciones: 1 productos completos'),
        findsOneWidget,
      );
      expect(find.textContaining('Nuevos: 0 productos'), findsOneWidget);
      expect(find.textContaining('Con cambios: 0 productos'), findsOneWidget);
      expect(
        find.textContaining('Eliminar producto completo: Camiseta (P)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 variantes: Chica (Chica), Grande (Grande)'),
        findsOneWidget,
      );
    },
  );
}
