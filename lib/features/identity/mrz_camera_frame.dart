import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';

/// Converts a streamed [CameraImage] into the buffer format expected by ML Kit
/// without writing any frame to disk.
class MrzCameraFrame {
  const MrzCameraFrame._();

  static InputImage toInputImage({
    required CameraImage image,
    required CameraDescription description,
    required DeviceOrientation deviceOrientation,
  }) {
    final rotation = rotationFor(
      sensorOrientation: description.sensorOrientation,
      lensDirection: description.lensDirection,
      deviceOrientation: deviceOrientation,
    );
    final size = Size(image.width.toDouble(), image.height.toDouble());

    switch (image.format.group) {
      case ImageFormatGroup.bgra8888:
        final plane = image.planes.first;
        return InputImage.fromBytes(
          bytes: Uint8List.fromList(plane.bytes),
          metadata: InputImageMetadata(
            size: size,
            rotation: InputImageRotation.rotation0deg,
            format: InputImageFormat.bgra8888,
            bytesPerRow: plane.bytesPerRow,
          ),
        );

      case ImageFormatGroup.nv21:
        if (image.planes.length >= 3) {
          return InputImage.fromBytes(
            bytes: _yuv420ToNv21(image),
            metadata: InputImageMetadata(
              size: size,
              rotation: rotation,
              format: InputImageFormat.nv21,
              bytesPerRow: image.width,
            ),
          );
        }
        final plane = image.planes.first;
        return InputImage.fromBytes(
          bytes: Uint8List.fromList(plane.bytes),
          metadata: InputImageMetadata(
            size: size,
            rotation: rotation,
            format: InputImageFormat.nv21,
            bytesPerRow: plane.bytesPerRow,
          ),
        );

      case ImageFormatGroup.yuv420:
        return InputImage.fromBytes(
          bytes: _yuv420ToNv21(image),
          metadata: InputImageMetadata(
            size: size,
            rotation: rotation,
            format: InputImageFormat.nv21,
            bytesPerRow: image.width,
          ),
        );

      default:
        throw StateError(
          'Định dạng khung hình camera không hỗ trợ: ${image.format.group.name}',
        );
    }
  }

  /// Maps the physical sensor rotation plus the current UI orientation to the
  /// rotation ML Kit needs. Front cameras rotate in the opposite direction.
  @visibleForTesting
  static InputImageRotation rotationFor({
    required int sensorOrientation,
    required CameraLensDirection lensDirection,
    required DeviceOrientation deviceOrientation,
  }) {
    final deviceDegrees = switch (deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final degrees = lensDirection == CameraLensDirection.front
        ? (sensorOrientation + deviceDegrees) % 360
        : (sensorOrientation - deviceDegrees + 360) % 360;
    return InputImageRotationValue.fromRawValue(degrees) ??
        InputImageRotation.rotation0deg;
  }

  static Uint8List _yuv420ToNv21(CameraImage image) {
    if (image.planes.length == 1) {
      return Uint8List.fromList(image.planes.first.bytes);
    }

    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final ySize = width * height;
    final out = Uint8List(ySize + ySize ~/ 2);
    var position = 0;

    for (var row = 0; row < height; row++) {
      final start = row * yPlane.bytesPerRow;
      out.setRange(position, position + width, yPlane.bytes, start);
      position += width;
    }

    final uvHeight = height ~/ 2;
    final uvWidth = width ~/ 2;
    for (var row = 0; row < uvHeight; row++) {
      for (var col = 0; col < uvWidth; col++) {
        final vIndex =
            row * vPlane.bytesPerRow + col * (vPlane.bytesPerPixel ?? 1);
        final uIndex =
            row * uPlane.bytesPerRow + col * (uPlane.bytesPerPixel ?? 1);
        out[position++] = vPlane.bytes[vIndex];
        out[position++] = uPlane.bytes[uIndex];
      }
    }

    return out;
  }
}
