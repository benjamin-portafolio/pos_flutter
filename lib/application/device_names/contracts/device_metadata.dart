import 'validation.dart';

class DeviceMetadata {
  const DeviceMetadata({
    required this.platform,
    required this.manufacturer,
    required this.modelCode,
    required this.modelLabel,
  });
  final String platform;
  final String? manufacturer;
  final String? modelCode;
  final String? modelLabel;
  factory DeviceMetadata.fromJson(Object? value) {
    final j = obj(value);
    keys(j, ["platform", "manufacturer", "model_code", "model_label"], true);
    final result = DeviceMetadata(
      platform: text(j['platform']),
      manufacturer: metadataText(j['manufacturer'], 80),
      modelCode: metadataText(j['model_code'], 120),
      modelLabel: metadataText(j['model_label'], 120),
    );
    canonicalModel(result.toJson());
    return result;
  }
  Map<String, Object?> toJson() => {
    'platform': platform,
    'manufacturer': manufacturer,
    'model_code': modelCode,
    'model_label': modelLabel,
  };
}
