# Lector físico HID en Inventario

Fecha: 2026-12-02. Base: `e759964`. Windows, Flutter 3.44.4 / Dart 3.12.2,
sobre SQLite de pruebas aislada.

## Comportamiento

Artículos mantiene el buscador editable y enfocado desde el catálogo. Como en
Caja, Enter entrega una entrada completa, normalizada con `CodigoBarras`;
las consultas textuales conservan su contenido y el debounce del catálogo.
No se agregan heurísticas de velocidad. Un Enter repetido sin nuevo contenido
no vuelve a entregar el código. Dos envíos completos son intenciones distintas.

`InventoryBarcodeSearch` coordina únicamente captura, foco y cola en memoria.
La resolución empieza en el siguiente frame, conserva las entradas ya aceptadas
y procesa una sola ruta a la vez. Durante el recorrido se suspende la admisión;
al volver se recuperan foco y pendientes. Otro campo o control enfocado
intencionalmente conserva el teclado. Una ruta cubierta, una ventana sin foco
o una aplicación en segundo plano no admiten entradas. Desmontar el buscador
descarta su cola; las consultas de la ruta cerrada no navegan después.

`InventoryBarcodeFlowScreen.initialCode` evita abrir la cámara para HID. Desde
la normalización en adelante, ambos accesos comparten consulta exacta, selector
de coincidencias, edición con variante destacada, aviso desconocido, selector,
confirmación de asignación/reemplazo y alta con código precargado. Se mantienen
`ArticleFormScreen`, los comandos y los eventos actuales. No cambian Caja,
ventas, movimientos, básculas, sincronización ni esquema.

## Pruebas enfocadas

Se agregaron nueve casos de integración en
`test/presentation/pages/gestion_inventario/articulos/inventory_barcode_flow_test.dart`:
captura sin tap previo, repetición del callback, variante correcta, cancelación,
retorno del foco, búsqueda textual, pestañas y diálogos, coincidencias múltiples,
opciones de desconocidos, cancelación de asignación/alta, conservación de cola,
callback cubierto, consulta abandonada y ciclo de vida/foco de ventana.

Dos casos en `inventory_barcode_search_test.dart` verifican que recuperar la
aplicación respeta tanto otro campo editable como un botón con foco y rechaza
callbacks del buscador desenfocado.

Las dos pruebas existentes de cámara que volvían directamente de `paused` a
`resumed` ahora recorren `hidden` e `inactive` antes de `resumed`. La comparación
con los dos archivos de producción originales pasó esos casos (2/2); el nuevo
campo inicialmente enfocado instala un listener de Flutter que exige las
transiciones válidas. Se corrigió la simulación, sin cambiar la cámara.

## Resultados y límites de la ejecución

| Verificación | Resultado |
|---|---|
| `dart analyze`, código final | Salida 0, `No issues found!` |
| `flutter test test/presentation/pages/gestion_inventario/inventory_management_screen_test.dart test/presentation/pages/gestion_inventario/articulos/inventory_barcode_flow_test.dart --reporter expanded`, código final | Salida 0, **67 aprobadas**, 1:12; incluye cámara y nueve casos HID nuevos |
| `flutter test test/presentation/pages/gestion_inventario/articulos/inventory_barcode_search_test.dart --reporter expanded`, proceso nuevo con código final | Salida 0, **2 aprobadas**, 0:01; foco intencional y reanudación de cola |
| Regresión enfocada inicial de Inventario y los dos archivos HID de Caja | **247 aprobadas, 1 fallo**: segundo plano durante asignación de Caja, también reproducido en HEAD |
| `flutter test --reporter expanded` | Salida 1, **3837 aprobadas, 39 omitidas, 86 fallos**, 29:27. La suite global no está verde |
| Repetición de 84 fallos ajenos al componente nuevo sobre HEAD | **82 fallan otra vez; 2 pasan aislados**, en 24 archivos y seis lotes con selección por nombre exacto |
| Repetición de los dos intermitentes con código final | Salida 0, **2 aprobadas**, 1:14 |
| `git diff --check` y revisión de imports/referencias | Sin errores ni piezas nuevas sin consumidor |

La corrida global comenzó antes del último ajuste del listener que reanuda la
cola al recuperar el foco. En ese proceso fallaron los dos nuevos casos de
reanudación; ambos pasan recompilados en un proceso nuevo con el código final.
No se repitió la suite global después de ese ajuste: la validación final del
alcance corresponde a las **67 + 2 pruebas** indicadas arriba.

Para comparar los otros 84 fallos se sustituyeron temporalmente los dos archivos
de producción modificados por su contenido de HEAD, se seleccionaron los mismos
nombres con `--name` y se restauraron los bytes finales en `finally`, comprobando
sus hashes. El componente nuevo queda sin consumidores en el código original.
La comparación no atribuye los dos nuevos casos de foco al árbol base.

Los 82 fallos reproducidos incluyen fixtures con rutas absolutas de macOS que
no existen en Windows, ensayos de subprocesos/cierre abrupto, errores de archivos
bloqueados o renombrado, firmas de esquema y pruebas existentes de Caja. No se
modificaron esos contratos, fixtures, persistencia ni recorridos.

Los otros dos casos pasan aislados tanto con HEAD como con la implementación
final y se registran como intermitentes, sin afirmar una causa definitiva:

- `supplier_local_acceptance_test.dart`: F5 con proveedores; en la corrida global
  falló `ensureVisible` al buscar `article_variant_card_*` (línea 312), con
  `Bad state: No element`. Ya existe un registro del mismo caso en
  [la verificación de básculas](weighing_windows_verification.md).
- `local_reads_test.dart`: `same fixtures: cash snapshots and sale adjustment
  delivery states`; timeout de 30 segundos en la corrida global. No ejecuta la
  captura HID ni la interfaz de Inventario.

La [comparación por caso y hashes finales](evidence/inventory_hid_comparison.json)
contiene los 84 nombres, archivos y resultados sobre HEAD. Los logs completos
permanecen localmente en los archivos `.codex-inventory-hid-*.log` indicados en
ese manifiesto; no se incluyen en Git. No hubo cambios de esquema, por lo que
no corresponde regenerar Drift ni el ER.

## Hardware pendiente

1. Probar un lector HID real con terminador Enter en el catálogo, búsqueda
   manual, códigos compartidos/desconocidos, cancelación y retorno desde alta,
   edición, selector y confirmación.
2. Verificar foco al cambiar de ventana/aplicación, recorrer botones con Tab,
   leer durante diálogos/formularios y salir de Inventario. Confirmar que las
   lecturas no se entregan al catálogo cubierto y que se recupera la recepción.
3. Probar ráfagas consecutivas y terminadores repetidos con el modelo/configuración
   real. Las pruebas automatizadas no certifican compatibilidad física.
