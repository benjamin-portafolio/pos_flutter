/// Resultado de una intención completa, independiente del dispositivo lector.
enum SaleBarcodeReadOutcome {
  added,
  customerSelected,
  customerNotSelected,
  notFound,
  selectionCancelled,
  quantityCancelled,
  unitUnavailable,
  interrupted,
}
