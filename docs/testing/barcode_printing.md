# Verificación de impresión de códigos generados

Fecha: 2026-12-01. Datos ficticios y bases efímeras, sin migraciones en datos del usuario.

## Resultados

- `dart run build_runner build`: aprobado; Drift regenerado para v14.
- `dart analyze`: sin incidencias.
- Suite enfocada de impresión, generación, migración, recuperación y widgets:
  **165 aprobadas**. Incluye filtros combinados, categorías, selección/reset,
  procedencia acreditada, colisiones globales antes de filtros, variantes/artículos
  inactivos, reemplazos, cancelaciones, reloj de emisión local, fecha online original,
  reintento, bloque reservado sin emisiones, consumo offline, pull y contrato tipado.
- Snapshot/restore real con diario conserva fecha conocida, desconocida y emisiones
  canceladas sin asignar. Migración v13→v14 conserva issues/claims con null; rollback
  y reapertura son seguros. Regresiones acreditadas desde v8/v12 incluidas.
- DST: `TZ=America/New_York flutter test test/application/barcode_printing/barcode_printing_test.dart --plain-name 'DST calendar'`
  aprobado: días locales de 23 y 25 horas y ambos extremos de sus límites UTC.
- Widgets: selección vacía deshabilita salida; error de columnas explícito;
  revalidación de asignación actual antes de generar; misma instancia de documento
  para guardar/imprimir; doble operación bloqueada; cancelación normal; errores
  de guardado e impresión recuperables.
- PDF: Carta/A4, textos extensos, múltiples categorías, continuación, ceros iniciales,
  32 dígitos, rechazo de columnas 3/4 incompatibles, duplicados y selección vacía.
  Muestra de 40 códigos en 3 páginas generada con el renderer real; Poppler renderizó
  las tres páginas y se inspeccionaron nombres, barras, zonas blancas, márgenes,
  tarjetas, categorías y pies. pypdf verificó los 40 códigos textuales exactos y
  únicos, páginas, continuaciones y ausencia de precios.
- `flutter build macos --debug`: aprobado; plugin printing enlazado y entitlements.
- `flutter build apk --debug`: aprobado. Warnings de dependencias/toolchain existentes.
- `flutter build web`: no aprobado por importación de dart:ffi desde la base SQLite
  nativa existente. No se presenta web como plataforma operativa del POS.
- Backend: `npx tsc -p tsconfig.build.json --noEmit` aprobado; Jest general **675
  aprobadas, 423 omitidas**. PostgreSQL real aislado puerto 55439: **25 aprobadas**
  de generación/HTTP/contrato/migración, incluidas fecha online estable ante
  concurrencia, consumo offline y rechazo de alterar fecha conocida. La migración
  no fecha históricos ni bloques anticipados. ESLint de servicio, puerto,
  validador y nueva migración/prueba aprobado. `npm run build` encontró ENOTEMPTY
  en dist/barcodes del checkout; la compilación TypeScript explícita sí pasa.
- Exportador ER: 48 tablas SQLite v14 creadas en memoria. Se renovó captura
  PostgreSQL por SELECT de metadatos de la conexión disponible, **53 tablas**,
  donde la nueva migración aún no está instalada. ER regenerado y `--check` aprobado.

La suite global Flutter se ejecutó con **3812 aprobadas, 41 omitidas y 1 fallo**:
`physical_barcode_assignment_test.dart`, «segundo plano conserva asignación y exige
reanudar antes de agregar», esperaba una línea y encontró dos. Es el mismo caso
acreditado en baseline f4a1692 por el trabajo anterior de generación (ver
[su evidencia](barcode_generation.md)); no se omitió ni se modificó este test.
Esta ejecución global precede únicamente a las últimas pruebas adicionales y al
rechequeo de catálogo en la pantalla de impresión, cubiertos por la suite enfocada.
No se declara suite global verde.

## Reproducción

```sh
dart run build_runner build
dart analyze
flutter test
flutter test test/application/barcode_printing test/application/barcodes test/data/local/barcodes test/data/local/recovery test/data/local/drift/offer_pricing_migration_test.dart test/presentation/pages/gestion_inventario/articulos/barcode_print_screen_test.dart
BARCODE_SAMPLE_PDF="$PWD/output/pdf/codigos_barras_muestra.pdf" flutter test test/application/barcode_printing/barcode_printing_test.dart
```

Backend, con clúster desechable exclusivo en 127.0.0.1:55439 y rol
pos_barcode_test (nunca ejecutar estas suites contra una base de negocio):

```sh
npx tsc -p tsconfig.build.json --noEmit
npm test -- --runInBand
RUN_BARCODE_POSTGRES=1 npm test -- --runInBand --testPathPatterns='barcodes/|AddBarcodeGenerationDate'
```

## Pendientes físicos y operativos

No se imprimió en papel ni se probó un lector físico. Antes de una tirada,
comprobar tamaño real/100 %, papel elegido, escalado del driver, márgenes de la
impresora y lectura de códigos cortos y de 32 dígitos. Build y fakes no acreditan
compatibilidad física. Windows/iOS requieren su build y ensayo nativo. La migración
PostgreSQL permanece pendiente de despliegue; no se actualizó ningún servicio real.
No incluye etiquetas adhesivas, térmicas ni historial de impresión.


## Revisión visual contra el script original (2026-12-01)

Se corrigieron fuente, baselines y elección de conjuntos de Code 128. La muestra
vigente usa exactamente Vera y VeraBd del ReportLab del generador, redistribuidas
con `assets/fonts/bitstream-vera-license.txt`. Se conservan todos los identificadores.
`reference_code128.json` contiene patrones obtenidos directamente del script
(67 casos, longitudes 1–32, ceros iniciales y código interno de 32 dígitos), además
del SHA-256 de la referencia usada. El test compara el ancho de cada barra/espacio;
incluye el caso de tres dígitos que ReportLab mantiene enteramente en B.

Comparación directa de los dos PDFs con los mismos datos y formato: tres páginas,
40 códigos, 2284 rectángulos de barras. Coincidencia de patrón, ancho, altura y
posición; delta máximo 0.00009 pt, por precisión de serialización. Poppler renderizó
ambos y se inspeccionaron las páginas corregidas, nombres, encabezados, separación
barras/texto, márgenes y continuación. La muestra anterior se sustituyó por el
resultado corregido. No se acredita lectura física ni impresión en papel.


La misma comparación directa también pasó para Carta y A4 con tres y cuatro
columnas (40 códigos cortos): mismo número de páginas y misma geometría de todas
las barras, delta máximo 0.00005 pt. Suite enfocada de impresión y widgets tras la
corrección: 18 pruebas aprobadas. Las pruebas cargan las fuentes desde assets y
cubren renders repetidos, validaciones y acciones de salida. Build macOS actualizado
aprobado, incluidas las fuentes locales. La corrección no requiere migración ni
cambia datos o códigos existentes.


Cierre de la revisión: `dart analyze` sin incidencias; suite global Flutter
3821 aprobadas, 41 omitidas y un fallo, el mismo caso previo «segundo plano
conserva asignación y exige reanudar antes de agregar» del lector físico.
No se modificó ni se omitió esa prueba. La aplicación macOS compilada contiene
ambas fuentes y su licencia en flutter_assets. Se entrega además la muestra
corregida con nombre independiente para distinguirla de la vista previa anterior:
`output/pdf/codigos_barras_muestra_corregida.pdf`.


Aplicación operativa autorizada (2026-12-01, México): la migración PostgreSQL de
fecha de emisión quedó instalada en la conexión pos_nest/public. Se verificaron
respaldo restaurable, conservación de 53 tablas/2017 variantes, columnas nullable,
fechas históricas desconocidas y huella/revisión 12. Los pendientes de migración
mencionados antes corresponden al estado previo. No se consumieron códigos para
probar. La API estaba detenida al terminar y requiere reiniciar el proceso Nest.
Evidencia detallada: pos-nest/docs/barcode_generation.md y manifiesto privado del
respaldo de esta operación. El ER vigente fue renovado contra lo instalado.


## Revisión de formatos cortos (2026-12-02)

El estado vigente de formato, migraciones, conservación y pruebas está en
[verificación de códigos cortos](compact_barcodes.md). Las secciones anteriores
conservan evidencia histórica; no describen el formato nuevo ni su activación.
