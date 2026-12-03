import '../../application/weighing/scale_failure.dart';
import '../../application/weighing/scale_measurement.dart';
import '../../application/weighing/scale_weight.dart';

/// CR-delimited ASCII based on the connected BAR-8RS (2026-10-20).
/// The split tens/ones layout was captured at 10.310 kg on 2026-12-03.
/// Optional ASCII spaces around the explicit unit are a provisional extension;
/// these padding variations still require verification with the physical scale.
/// No inferred stability flags, implicit units, prices or control commands.
class RhinoBar8RsProtocol {
  static const weightRequest = <int>[0x50]; // Manufacturer's read-only 'P'.
  static const maxFrameBytes = 64;
  static final _frame = RegExp(r'^ *([+-]?[0-9]+)\.([0-9]+) *([A-Za-z]+) *$');
  // Exact fixed layout observed on the wire: " 1 0.310 kg". Do not strip
  // arbitrary internal spaces: that could turn a damaged frame into a weight.
  static final _splitIntegerFrame = RegExp(
    r'^ ([1-9]) ([0-9])\.([0-9]{3}) kg$',
  );
  static final _maxGrams = BigInt.from(9007199254740991);
  final _buffer = <int>[];
  bool _discarding = false;
  bool _afterCr = false;

  int get bufferedBytes => _buffer.length;

  void reset() {
    _buffer.clear();
    _discarding = false;
    _afterCr = false;
  }

  List<ScaleMeasurement> add(List<int> bytes) {
    final result = <ScaleMeasurement>[];
    for (final byte in bytes) {
      if (byte == 10 && _afterCr) {
        _afterCr = false;
        continue;
      }
      _afterCr = byte == 13;
      if (byte == 13) {
        if (_discarding) {
          _discarding = false;
        } else {
          final reading = _parse(String.fromCharCodes(_buffer));
          result.add(
            reading.failure == ScaleFailure.invalidFrame ||
                    reading.failure == ScaleFailure.unsupportedUnit
                ? ScaleMeasurement(
                    failure: reading.failure,
                    rejectedFrameHex: _hex([..._buffer, byte]),
                  )
                : reading,
          );
        }
        _buffer.clear();
      } else if (!_discarding) {
        if (byte < 32 || byte > 126 || _buffer.length == maxFrameBytes) {
          // Report immediately, then discard the WHOLE damaged frame. Never
          // reinterpret a valid-looking suffix after a noisy/oversized prefix.
          result.add(
            ScaleMeasurement(
              failure: ScaleFailure.invalidFrame,
              rejectedFrameHex: _hex([..._buffer, byte]),
            ),
          );
          _buffer.clear();
          _discarding = true;
        } else {
          _buffer.add(byte);
        }
      }
    }
    return result;
  }

  static String _hex(List<int> bytes) =>
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ');

  ScaleMeasurement _parse(String frame) {
    final split = _splitIntegerFrame.firstMatch(frame);
    final normalized = split == null
        ? frame
        : '${split[1]}${split[2]}.${split[3]} kg';
    final match = _frame.firstMatch(normalized);
    if (match == null) {
      return const ScaleMeasurement(failure: ScaleFailure.invalidFrame);
    }
    // Only kg was physically verified. 'g', lb and absent units are rejected
    // until an explicit protocol extension has its own physical evidence.
    if (match[3] != 'kg') {
      return const ScaleMeasurement(failure: ScaleFailure.unsupportedUnit);
    }
    final fraction = match[2]!;
    final coefficient = BigInt.parse('${match[1]}$fraction');
    final divisor = BigInt.from(10).pow(fraction.length);
    final numerator = coefficient * BigInt.from(1000);
    if (numerator.remainder(divisor) != BigInt.zero) {
      return const ScaleMeasurement(
        failure: ScaleFailure.unrepresentableWeight,
      );
    }
    final grams = numerator ~/ divisor;
    if (grams.abs() > _maxGrams) {
      return const ScaleMeasurement(failure: ScaleFailure.overflow);
    }
    return ScaleMeasurement(
      weight: ScaleWeight(
        coefficient: coefficient,
        decimalPlaces: fraction.length,
        unit: ScaleUnit.kg,
        grams: grams.toInt(),
      ),
      failure: grams <= BigInt.zero ? ScaleFailure.nonPositive : null,
    );
  }
}
