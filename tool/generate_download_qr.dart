import 'dart:io';

import 'package:qr/qr.dart';

void main(List<String> arguments) {
  if (arguments.length != 2) {
    stderr.writeln('Usage: dart run tool/generate_download_qr.dart <url> <output.svg>');
    exitCode = 64;
    return;
  }

  final qrCode = QrCode.fromData(
    data: arguments[0],
    errorCorrectLevel: QrErrorCorrectLevel.M,
  );
  final image = QrImage(qrCode);
  const quietZone = 4;
  final size = image.moduleCount + (quietZone * 2);
  final paths = StringBuffer();

  for (var row = 0; row < image.moduleCount; row += 1) {
    for (var column = 0; column < image.moduleCount; column += 1) {
      if (image.isDark(row, column)) {
        paths.write('M${column + quietZone} ${row + quietZone}h1v1h-1z');
      }
    }
  }

  final svg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $size $size" shape-rendering="crispEdges" role="img" aria-labelledby="title description">
  <title id="title">Android pilot app download QR code</title>
  <desc id="description">Scan to download School Service Monitor version 1.0.0 build 2.</desc>
  <rect width="$size" height="$size" fill="#ffffff"/>
  <path d="$paths" fill="#111827"/>
</svg>
''';

  File(arguments[1])
    ..createSync(recursive: true)
    ..writeAsStringSync(svg);
}
