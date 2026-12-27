import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart' hide fail;
import 'package:pos_flutter/application/device_names/contracts/validation.dart';
import 'package:pos_flutter/application/device_names/contracts/device_metadata.dart';
import 'package:pos_flutter/application/device_names/contracts/device_register.dart';
import 'package:pos_flutter/application/device_names/contracts/device_edit.dart';
import 'package:pos_flutter/application/device_names/contracts/device_profile.dart';
import 'package:pos_flutter/application/device_names/contracts/device_confirmation.dart';
import 'package:pos_flutter/application/device_names/contracts/device_directory.dart';
import 'package:pos_flutter/application/device_names/contracts/device_error.dart';

void main() {
  final fixture =
      jsonDecode(File('test/fixtures/device_names/s1.json').readAsStringSync())
          as Map;
  for (final c in fixture['cases'] as List) {
    test('S1 rev.2 ${c['id']}', () {
      Object? parse() {
        final input = c['input'];
        return switch (c['kind']) {
          'alias' => alias(input),
          'model' => (() {
            final m = DeviceMetadata.fromJson(input);
            return {'metadata': m.toJson(), ...canonicalModel(m.toJson())};
          })(),
          'register' => DeviceRegister.fromJson(input).toJson(),
          'edit' => DeviceEdit.fromJson(input).toJson(),
          'profile' => DeviceProfile.fromJson(input).toJson(),
          'confirmation' => DeviceConfirmation.fromJson(input).toJson(),
          'directory' => DeviceDirectory.fromJson(input).toJson(),
          'error' => DeviceError.fromJson(input).toJson(),
          _ => fail(),
        };
      }

      if (c.containsKey('error')) {
        expect(
          parse,
          throwsA(
            isA<ContractError>().having((e) => e.code, 'code', c['error']),
          ),
        );
      } else {
        expect(parse(), c['expected']);
      }
    });
  }
}
