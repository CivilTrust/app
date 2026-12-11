import 'package:camera/camera.dart';
import 'package:civiltrust_app/features/identity/document_reader_parser.dart';
import 'package:civiltrust_app/features/identity/mrz_camera_frame.dart';
import 'package:civiltrust_app/features/identity/mrz_scan_gate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';

DocumentAutofillResult _result({
  String key = 'L898902C36UTO7408122F1204159',
  bool checkDigitsValid = true,
}) => DocumentAutofillResult(
  sourceKind: DocumentAutofillSource.mrzPassport,
  documentType: 'ho-chieu',
  documentNumber: 'L898902C3',
  fullName: 'ERIKSSON ANNA MARIA',
  mrzBacKey: key,
  checkDigitsValid: checkDigitsValid,
);

void main() {
  group('MrzScanGate', () {
    test('requires two consecutive reads of the same valid MRZ', () {
      final gate = MrzScanGate();
      final start = DateTime(2026, 12, 11, 9);

      expect(gate.add(_result(), at: start), MrzScanDecision.holding);
      expect(gate.stableReads, 1);

      expect(
        gate.add(_result(), at: start.add(const Duration(milliseconds: 350))),
        MrzScanDecision.confirmed,
      );
      expect(gate.stableReads, 2);
    });

    test('never confirms an MRZ whose check digits are invalid', () {
      final gate = MrzScanGate();
      final start = DateTime(2026, 12, 11, 9);

      expect(
        gate.add(_result(checkDigitsValid: false), at: start),
        MrzScanDecision.searching,
      );
      expect(
        gate.add(
          _result(checkDigitsValid: false),
          at: start.add(const Duration(milliseconds: 100)),
        ),
        MrzScanDecision.searching,
      );
      expect(gate.candidate, isNull);
    });

    test('a different document restarts stability counting', () {
      final gate = MrzScanGate();
      final start = DateTime(2026, 12, 11, 9);

      gate.add(_result(key: 'AAAA'), at: start);
      expect(
        gate.add(
          _result(key: 'BBBB'),
          at: start.add(const Duration(milliseconds: 200)),
        ),
        MrzScanDecision.holding,
      );
      expect(gate.stableReads, 1);
      expect(gate.candidate?.mrzBacKey, 'BBBB');
    });

    test('reads outside the stability window restart counting', () {
      final gate = MrzScanGate();
      final start = DateTime(2026, 12, 11, 9);

      gate.add(_result(), at: start);
      expect(
        gate.add(_result(), at: start.add(const Duration(seconds: 3))),
        MrzScanDecision.holding,
      );
      expect(gate.stableReads, 1);
    });

    test(
      'an unreadable frame keeps a recent candidate but expires stale ones',
      () {
        final gate = MrzScanGate();
        final start = DateTime(2026, 12, 11, 9);

        gate.add(_result(), at: start);
        gate.markUnreadable(at: start.add(const Duration(milliseconds: 300)));
        expect(gate.stableReads, 1);

        gate.markUnreadable(at: start.add(const Duration(seconds: 3)));
        expect(gate.stableReads, 0);
        expect(gate.candidate, isNull);
      },
    );
  });

  group('MrzCameraFrame.rotationFor', () {
    test('back camera subtracts the device rotation', () {
      expect(
        MrzCameraFrame.rotationFor(
          sensorOrientation: 90,
          lensDirection: CameraLensDirection.back,
          deviceOrientation: DeviceOrientation.portraitUp,
        ),
        InputImageRotation.rotation90deg,
      );
      expect(
        MrzCameraFrame.rotationFor(
          sensorOrientation: 90,
          lensDirection: CameraLensDirection.back,
          deviceOrientation: DeviceOrientation.landscapeLeft,
        ),
        InputImageRotation.rotation0deg,
      );
      expect(
        MrzCameraFrame.rotationFor(
          sensorOrientation: 270,
          lensDirection: CameraLensDirection.back,
          deviceOrientation: DeviceOrientation.portraitUp,
        ),
        InputImageRotation.rotation270deg,
      );
    });

    test('front camera adds the device rotation', () {
      expect(
        MrzCameraFrame.rotationFor(
          sensorOrientation: 270,
          lensDirection: CameraLensDirection.front,
          deviceOrientation: DeviceOrientation.portraitUp,
        ),
        InputImageRotation.rotation270deg,
      );
      expect(
        MrzCameraFrame.rotationFor(
          sensorOrientation: 270,
          lensDirection: CameraLensDirection.front,
          deviceOrientation: DeviceOrientation.landscapeLeft,
        ),
        InputImageRotation.rotation0deg,
      );
    });
  });
}
