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

SQLite v18 requiere apertura por prepareAppDatabase; no borrar ni reiniciar bases.
Regenerar Drift y el ER al cambiar tablas. NestJS requiere E1 y la migración E2
CreateCustomerLoyalty1796688000000; customer_loyalty_v1 verifica instalación
antes de anunciarse. No iniciar sync en standalone. Los canjes quedan fuera.
