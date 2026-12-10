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

SQLite v19 requiere apertura por prepareAppDatabase; no borrar ni reiniciar bases.
Regenerar Drift y el ER al cambiar tablas. NestJS requiere E1 y la migración E2
CreateCustomerLoyalty1796688000000; customer_loyalty_v1 verifica instalación
antes de anunciarse. No iniciar sync en standalone. Los canjes quedan fuera.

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
