# Tarjetas y puntos

Contrato operativo, decisiones, uso y evidencia en el vault:
`08 - Roadmap/Tarjetas de clientes y puntos/Segunda entrega.md`.
Raíz del vault: `/Users/benjamin/Library/CloudStorage/GoogleDrive-benjamin94833@gmail.com/My Drive/Projects/POS/analisis ` (espacio final).

Flujo: CustomerCardScanFlow → CustomerLoyaltyCommandService → evento tipado →
CustomerLoyaltyEventHandler → proyecciones Drift. La selección de borrador es
sale_draft/not_required. Confirmar venta congela LoyaltySaleSnapshot, aplica
venta y proyección de puntos en la misma transacción. LoyaltyCalculator y
LoyaltyLedger conservan aritmética entera y reversos históricos, sin imports de UI.

CustomerLoyaltyStore expone consulta de tarjeta, saldo e historial; el saldo se
reconstruye desde movimientos, sin un contador mutable. DriftCustomerLoyaltyStore
se actualiza con ventas, abonos/FIFO, ajustes comerciales y cambios de evidencia
sync. Catálogo/escaneo de productos no concede puntos. Una venta histórica sin
snapshot loyalty permanece sin puntos. Los conflictos de asignación/programa
bloquean puntos, preservando cliente y venta originales.

Cobro optimizado (2026-12-11): `rebuildSale` consulta y actualiza únicamente
los movimientos y devoluciones de la venta afectada. No reproduce las ventas
anteriores, incluidas las que no tenían cliente/programa. La venta y sus puntos
siguen confirmándose en la misma transacción; una falla revierte ambos.
`rebuildCustomerCredits` limita la actualización a los créditos del cliente
afectado por FIFO, abonos o anticipos. El cobro a crédito utiliza esa actualización
una sola vez. El acuse de venta y los cambios de estado de ventas/abonos usan
también el alcance correspondiente, sin duplicar la reconstrucción al entregar.
`rebuild` conserva la reconstrucción completa para recuperación y cambios de
evidencia compartida (programa, asignaciones y conflictos). Los canjes permanecen
en sus eventos: ninguna de estas rutas elimina ni vuelve a aplicar sus débitos.
No cambia el esquema físico ni requiere migraciones.

Regresión: `test/application/customer_cards/loyalty_checkout_scope_test.dart`
verifica ambos modos (8 casos): no leer eventos históricos al cobrar ni al
acusar una venta en efectivo; venta sin cliente; acumulación y canje conservando
remanente; FIFO con abonos parciales, rechazo de abono y anticipo; aislamiento
entre clientes; equivalencia con reconstrucción completa; rollback y reintento
si falla la escritura de puntos. `dart analyze` sin incidencias. Las suites
existentes de acumulación/canje alcanzan sus comprobaciones de negocio pero
cuatro casos fallan al eliminar snapshots temporales bloqueados en Windows;
se reprodujo el mismo fallo de limpieza sobre HEAD anterior al cambio.
La ejecución final de las 8 regresiones nuevas junto a las suites de interfaz
`loyalty_redemption_ui_test.dart`, `customer_loyalty_ui_test.dart` y
`customer_account_test.dart` terminó con 29 pruebas aprobadas. La suite global
no está aprobada: se interrumpió tras 76 fallos, incluyendo fixtures con rutas
de macOS ausentes, comandos no portables, diferencias de digest y archivos
temporales bloqueados. No se atribuye cobertura global verde a este cambio.

SQLite v19 requiere apertura por prepareAppDatabase; no borrar ni reiniciar bases.
Regenerar Drift y el ER al cambiar tablas. NestJS requiere E1 y la migración E2
CreateCustomerLoyalty1796688000000; customer_loyalty_v1 verifica instalación
antes de anunciarse. No iniciar sync en standalone.

Canje manual: `CustomerLoyaltyPanel` ofrece «Canjear N puntos» en Caja y ficha
del cliente al alcanzar la meta con saldo disponible. `LoyaltyRedemptionDialog`
muestra beneficio, débito y sobrante; cancelar no escribe. Confirmar usa
`RedeemLoyaltyPointsCommand` con identidad estable y base del programa mostrado;
valida cliente activo, programa vigente y saldo en la misma transacción local.
Cada confirmación consume una meta y conserva el resto. No modifica la venta.

`loyalty_points_redeemed` / `customer_loyalty` usa como agregado el cliente.
El evento aplicado es el libro durable de canjes: congela programa, beneficio,
meta, cliente, fecha y antecedentes. `watchMovements` une compras/devoluciones
de loyalty_movements con estos débitos; `watchBalance` suma solo los aplicables.
No se añaden tablas, columnas, índices, migraciones ni un contador mutable.
Rebuild, eco y reintento no repiten débitos. Recuperación lógica y bootstrap
conservan y validan el contrato y sus referencias históricas.

Standalone mantiene not_required/cero event_refs/sin red. Server_sync exige
`loyalty_redemptions_v1` acreditada para capturar y vuelve a verificarla en push.
El servidor comparte el bloqueo transaccional de puntos con ventas/abonos/
devoluciones y valida saldo antes de aceptar. Un canje rechazado/en conflicto
permanece en historial como no aplicado y deja de restar saldo. El canje offline
es optimista: dos dispositivos pueden registrar intenciones antes de sincronizar;
el receptor decide cuál tiene fondos. No garantiza entrega física única offline.
Contrato, uso y evidencia: `08 - Roadmap/Tarjetas de clientes y puntos/Canje de puntos.md`.

Nuevas tarjetas: TC + 12 dígitos aleatorios, conservando lectura, contratos y PDF
de TC + 24 dígitos anteriores. No se recortan ni reemiten tarjetas existentes.
SQLite v19 amplía únicamente el CHECK de customer_cards.code y migra sobre
huella completa, con conservación de asignaciones y documentos. NestJS requiere
AddShortCustomerCardCodes1796774400000; la emisión en server_sync exige
customer_card_short_codes_v1, anunciada solo con el CHECK nuevo instalado.
Push verifica de nuevo esa capacidad para lotes cortos y conserva pendientes
si el receptor todavía exige el formato anterior.
Actualizar servidor y lectores antes de repartir tarjetas cortas. La edición del
programa mantiene customer_cards_v1. Un código más corto reduce el símbolo y la
entrada HID; la mejora física y la demora posterior requieren medición en equipo.

Consulta y reimpresión por cliente (2026-12-13): la ficha destaca los puntos
disponibles, separa pendientes de liquidación/en revisión, indica lo que falta
para la meta y permite desplegar movimientos. `CustomerAssignedCardsPanel`
observa las tarjetas del cliente por `CustomerCardRepository.watchAssignedCards`.
Sin asociación muestra «Sin tarjeta asociada». Con varias tarjetas permite
elegir una y seleccionar papel Carta/A4.

`CustomerCardReprintService` consulta asociación y estado antes y después de
renderizar, rechaza tarjetas inactivas, sin evidencia o con emisión/asignación
en conflicto/rechazada y exporta una sola tarjeta con el código y diseño
históricos. Reutiliza `CustomerCardPreviewScreen` para guardar, compartir e
imprimir los mismos bytes. Esta exportación individual no sustituye el PDF
original del lote ni escribe documentos, códigos, asociaciones, puntos o eventos.
Opera con SQLite local en ambos modos; no cambia esquema ni servidor.

Contrato y verificación: `08 - Roadmap/Tarjetas de clientes y puntos/Consulta y
reimpresion por cliente.md` del vault. Regresiones específicas:
`test/application/customer_cards/customer_card_reprint_test.dart` y
`test/presentation/pages/gestion_clientes/customer_card_reprint_ui_test.dart`.

Validación 2026-12-13: `dart analyze` sin incidencias; 59 pruebas focalizadas
aprobadas (reimpresión, clientes, canjes y Caja). `flutter test` completo:
4124 aprobadas, 44 omitidas y un fallo en
`physical_barcode_assignment_test.dart`, caso «segundo plano conserva asignación
y exige reanudar antes de agregar», línea 756: espera una partida y obtiene dos.
El mismo caso falla aislado tanto con este cambio como en un worktree de la base
`81e13ad`, con las mismas dependencias efectivas. La suite global no está verde;
el fallo del lector ya existe en la base y no se modifica en este alcance.
