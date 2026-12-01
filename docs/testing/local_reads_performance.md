# Rendimiento de Caja Hoy e Informes

Revisión del 30 de noviembre de 2026. Se optimizaron lecturas locales sin cambiar esquema, índices, migraciones, eventos de negocio ni sincronización. No se abrió ni modificó la base del usuario. El checkout estaba limpio al comenzar.

## Flujo y cambios

`CashManagementScreen` observaba `watchSessions`: una consulta de sesiones, dos consultas por sesión y consultas de eventos y pagos por cada movimiento congelado. La espera incluía toda esa reconstrucción. Ahora `watchSessionSummaries` obtiene metadatos y totales congelados de todos los cortes, sin leer su JSON ni cargar movimientos cerrados. Las cajas abiertas conservan movimientos y regularizaciones completos. El detalle usa `watchSession(id)` y conserva el stream en el estado del widget. `watchSessions` conserva su contrato completo para compartidas, consolidado y otros consumidores.

Los movimientos se leen juntos y se agrupan por sesión. Los eventos y pagos de snapshots se resuelven en lotes de hasta 500 identificadores, sin consultas por movimiento. Se conserva el orden original, los datos del evento de origen y la distinción entre proyección actual y evidencia congelada. No se recalculan los totales del corte a partir de proyecciones posteriores.

`ConfirmedSaleRepositoryImpl` usa `SaleAdjustmentRepositoryImpl`. Antes este último hacía joins sobre todos los eventos y buscaba los ajustes recorriendo todas las filas por cada venta. Ahora SQL selecciona confirmaciones aplicadas y filas con ajustes, y un mapa por `saleId` agrupa la historia una sola vez. No se excluyen ajustes por estado de entrega; se mantiene el cálculo original de revisiones y estados locales y oficiales.

Hoy y las consultas de Informes y sus desgloses usan lecturas por período. Se seleccionan originales por fecha del evento, o por tener un ajuste cuya fecha de negocio pertenece al período; se mantiene toda la historia del original seleccionado. SQL aún devuelve las filas de ajustes fuera del período para conservar esa historia. Las fechas de negocio se comparan como días ISO, sin convertirlas a UTC. Los calculadores siguen aplicando sus reglas existentes. Cambiar período reemplaza la suscripción; Hoy también lo hace al cambiar el día, incluso al reanudar. Los repositorios alternativos mantienen su lectura completa mediante fallback.

La pantalla principal de Caja y las de Hoy e Informes ya guardaban sus streams en estado: no se confirmó una recarga por cada `build` allí. El detalle de Caja sí construía el stream durante `build`; ahora lo conserva. Los StreamBuilder gestionan cancelación y sustitución. No se añadió caché persistente ni suscripción permanente.

## Reproducción aislada

```sh
flutter test test/performance/local_reads_test.dart
dart analyze
flutter test
```

El test conserva implementaciones anteriores en `test/performance/support` como oráculos. Usa SQLite temporal y elimina únicamente su directorio temporal al finalizar. Los datos se construyen con comandos y fixtures de contratos, nunca con una instalación real.

La fase de Caja contiene 47 sesiones, 4,006 movimientos y 3,840 movimientos congelados en 46 cortes; la última caja tiene 166 movimientos. Son movimientos financieros, por lo que esta medición no incluye el costo adicional antiguo de consultar un pago por cada movimiento de venta. La equivalencia de pagos de venta está cubierta además en `cash_repository_impl_test.dart`.

La fase de ventas conserva lo anterior y añade 3,864 confirmaciones y nueve anulaciones de transferencia desde fixtures independientes. La consulta antigua devuelve 11,978 filas de eventos: la composición sintética genera más eventos que los 7,137 de la referencia del usuario. Es una carga representativa por volumen, no una réplica de su base.

Cada lectura se mide hasta su primera emisión, tras completar la preparación. Un interceptor cuenta SELECT ejecutados y filas devueltas a Dart; estas filas no representan las filas que SQLite inspecciona internamente. El benchmark no afirma latencia de navegación/renderizado, arranque frío ni rendimiento físico Android. La ejecución es secuencial sobre la misma base, con cachés del sistema potencialmente calientes y otras pruebas ejecutándose en la Mac. No hay umbrales de tiempo en las aserciones.

## Mediciones

Una ejecución local con Flutter test en esta Mac:

| Lectura | Primera emisión ms | SELECT | Filas devueltas |
| --- | ---: | ---: | ---: |
| Caja anterior completa | 384.861 | 3935 | 7893 |
| Caja optimizada completa | 94.240 | 11 | 7893 |
| Caja inicial con resúmenes | 7.076 | 3 | 213 |
| Un corte en detalle | 7.483 | 4 | 167 |
| Ventas anteriores completas | 2325.922 | 1 | 11978 |
| Ventas optimizadas completas | 150.318 | 1 | 3873 |
| Ventas optimizadas de un día | 8.389 | 1 | 73 |

La lectura completa de Caja mantiene el mismo volumen funcional con 99.7% menos consultas; la inicial devuelve 97.3% menos filas. Ventas reduce las filas devueltas y elimina el recorrido ventas × eventos. Los tiempos orientan sobre esta carga y entorno; no prueban qué proporción de los 15 segundos del teléfono correspondía a cada costo.

## Regresiones y límites

Los oráculos comparan movimientos, snapshots, importes, fechas, IDs de venta y origen, operadores, dispositivos, regularizaciones y estados de entrega. Los fixtures de ventas recorren historia previa y anulaciones/devoluciones válidas, rechazos esperados y los cinco estados `not_required`, `delivered`, `pending`, `rejected` y `conflict`. Una prueba desplaza las fechas de negocio fuera del día original y separa revisiones entre períodos, compara toda la historia seleccionada y los totales/documentos del informe. Otra comprueba emisiones reactivas tras agregar un movimiento y cambiar la entrega, con cancelación explícita de la suscripción.

`flutter devices` solo encontró macOS, Chrome y un simulador iOS. Queda pendiente validar Caja, Hoy e Informes en Android físico con profile o release, usando una copia de ensayo y registrando primera presentación y actualizaciones. No se puede atribuir todavía la demora física a CPU, I/O, modo debug, volumen específico u otra causa del dispositivo.

## Estado de las verificaciones

- `dart analyze`: sin incidencias.
- Suite dirigida de Hoy, Informes, gestión de Caja y repositorio de Caja: 124 pruebas aprobadas.
- `test/performance/local_reads_test.dart`, versión final: tres pruebas aprobadas, incluida equivalencia con historia previa, períodos y mediciones.
- Comandos de anulación/devolución y consultas iniciales: 93 pruebas aprobadas en la primera verificación dirigida.
- Se ejecutó `flutter test` global dos veces. La suite no quedó verde: reproduce `physical_barcode_assignment_test.dart`, caso «segundo plano conserva asignación y exige reanudar antes de agregar», que espera una línea y obtiene dos. También falla al ejecutarlo aislado; no se modificaron los archivos de ese flujo.
- La segunda ejecución global tomó una versión intermedia de la nueva regresión que no envolvía en `Future.sync` un rechazo síncrono esperado de fixture inválido. Se corrigió la prueba y se repitió tanto aislada como el archivo completo de rendimiento: ambos pasan. No se presenta esa ejecución global como aprobada.
- `git diff --check`: sin errores. No hay cambios estructurales que requieran regenerar el ER.
