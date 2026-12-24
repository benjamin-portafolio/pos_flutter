# Tickets del corte de caja

Se ofrecen «Resumen de caja», «Ventas por producto» y «Ambos tickets» con vista previa. Tras cerrar, «Ver corte e imprimir» abre el detalle; el mismo botón «Imprimir corte» se conserva en el historial. Consultar y preparar no imprime automáticamente.

## Cálculo y alcance

- El efectivo, conteo, diferencia y movimientos se toman del cierre conservado (`closedMovements`), nunca de los movimientos posteriores ni de los resúmenes del listado.
- Gastos/salidas adicionales de efectivo: categoría y nota históricas del registro financiero. Abonos, devoluciones y conciliaciones se identifican por separado. Las ventas en efectivo se resumen sin repetir todos los cobros en el desglose de gastos.
- Transferencias y crédito no aumentan el cajón. Los gastos por transferencia se listan aparte.
- Las ventas en efectivo se vinculan por los pagos incluidos en el cierre. Las ventas de importe cero y las ventas con otros métodos se consultan por intervalo de apertura/cierre y terminal (miembros conocidos en caja compartida), limitadas a eventos conocidos antes del evento final. No representa el total de toda la empresa.
- Se usan snapshots históricos del producto; se agrupa por variante y unidad, con cantidades e importes BigInt. Precios distintos se acumulan por su importe real y no generan un precio unitario ficticio.
- Los ajustes comerciales no rechazados conocidos antes del cierre y con fecha efectiva anterior o igual se descuentan de las ventas originales incluidas. Devoluciones/anulaciones se desglosan aparte. Los reembolsos de ventas de turnos anteriores siguen visibles como salidas del cajón, sin convertirse en ventas negativas del turno actual.
- No se crea un nuevo snapshot persistente de ventas: una resolución comercial posterior de un conflicto puede modificar la rama comercial consultada al reimprimir. El efectivo congelado del cierre permanece intacto.
- Si falta evidencia del cierre o el detalle de una venta de efectivo, no se imprimen totales parciales presentados como completos.

## Impresión

Reutiliza perfiles e impresoras de Android/Windows. «Ambos» usa un solo envío reservado al mismo destino, codificando cada ticket con su alimentación/corte. Un fallo detiene el lote y no reintenta; si ya comenzó a escribir, informa posible impresión parcial. Revisar papel antes de repetir. No se modifica el esquema ni se añaden eventos o sincronización.

## Verificación

Pruebas enfocadas: `cash_cut_tickets_test.dart`, `cash_cut_report_repository_test.dart`, `cash_cut_print_screen_test.dart`, recorridos de `cash_management_test.dart` y lotes de `ticket_print_service_test.dart`. Cubren agrupación, unidades, precios, cancelación, efectivo congelado, selección de los tres formatos, exclusión de otros dispositivos/eventos posteriores y fallos de lote.

Pendiente ensayo físico de ambos formatos en impresora de 58/80 mm: comprobar legibilidad, avance/corte entre documentos y reimpresión individual desde historial. Los fakes no acreditan impresión física.

## Resultado de esta tarea

- `dart analyze`: sin incidencias (`cash_cut_analyze_final.log`).
- Verificación enfocada final: **82 aprobadas**, incluyendo contratos de tickets, consultas SQLite en memoria, selección/reintento, accesos tras cierre e historial, servicio por lotes, codificador y regresión de dimensiones (`cash_cut_final_targeted.log`). Se ejecutó sobre una copia temporal idéntica del código para evitar la DLL de SQLite bloqueada por la corrida global; no usa datos del usuario.
- `flutter test` global: **corrida interrumpida, no aprobada**, tras 2269 aprobadas y 84 fallos detectados. Entre los fallos hay fixtures con rutas del vault de macOS, archivos temporales bloqueados en Windows, workers de cierre abrupto y contrato/digest de fixtures. Evidencia parcial: `cash_cut_full_suite.log`. No se ampliaron los cambios para corregir esas áreas.
- `git diff --check`: sin incidencias. No cambió el esquema y no corresponde regenerar Drift/ER.
- Ensayo físico pendiente; las pruebas de bandas y envío simulado no acreditan salida en papel.
