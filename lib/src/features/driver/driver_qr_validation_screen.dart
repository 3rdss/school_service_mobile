import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';

class DriverQrValidationScreen extends StatefulWidget {
  const DriverQrValidationScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final ApiClient apiClient;

  @override
  State<DriverQrValidationScreen> createState() =>
      _DriverQrValidationScreenState();
}

class _DriverQrValidationScreenState extends State<DriverQrValidationScreen> {
  final TextEditingController _tokenController = TextEditingController();
  final MobileScannerController _scannerController = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  DriverQrValidationResult? _result;
  String? _errorMessage;
  bool _isValidating = false;
  bool _scannerPaused = false;
  String? _scannerMessage;

  @override
  void dispose() {
    _scannerController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _validateQrToken({String? scannedToken}) async {
    final token = (scannedToken ?? _tokenController.text).trim();
    if (token.isEmpty) {
      setState(() {
        _errorMessage = 'Enter or scan a QR token first.';
        _result = null;
      });
      return;
    }

    if (token.length != 64) {
      setState(() {
        _errorMessage = 'QR token should be 64 characters.';
        _result = null;
      });
      return;
    }

    await _scannerController.stop();
    if (mounted) {
      setState(() {
        _scannerPaused = true;
        _scannerMessage = 'Scanner paused while Laravel validates the QR.';
      });
    }

    setState(() {
      _isValidating = true;
      _errorMessage = null;
      _result = null;
    });

    try {
      final response = await widget.apiClient.post(
        '/driver/qr-validation',
        token: widget.session.token,
        body: {'qr_token': token, 'scan_source': 'qr'},
      );

      if (!response.isOk) {
        throw DriverQrValidationException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _result = DriverQrValidationResult.fromJson(response.body);
        _tokenController.clear();
        _scannerMessage = 'QR validated successfully.';
      });
    } on DriverQrValidationException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.message;
        _scannerMessage = 'Validation failed. You can scan again.';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage =
            'Unable to validate the QR token. Please check the API connection.';
        _scannerMessage = 'Validation failed. You can scan again.';
      });
    } finally {
      if (mounted) {
        setState(() => _isValidating = false);
      }
    }
  }

  Future<void> _resumeScanner() async {
    setState(() {
      _scannerPaused = false;
      _scannerMessage = 'Point the camera at the student QR code.';
      _errorMessage = null;
      _result = null;
    });

    try {
      await _scannerController.start();
    } on MobileScannerException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _scannerPaused = true;
        _scannerMessage = _scannerErrorMessage(exception);
      });
    }
  }

  Future<void> _handleScan(BarcodeCapture capture) async {
    if (_isValidating || _scannerPaused || _result != null) {
      return;
    }

    final token = capture.barcodes
        .map((barcode) => barcode.rawValue?.trim())
        .whereType<String>()
        .where((value) => value.isNotEmpty)
        .firstOrNull;

    if (token == null) {
      return;
    }

    _tokenController.text = token;
    await _validateQrToken(scannedToken: token);
  }

  void _finish() {
    Navigator.of(context).pop(_result != null);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          return;
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _finish,
            icon: const Icon(Icons.arrow_back),
          ),
          title: const Text('QR Validation'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Validate Student QR',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Scan the student QR code or paste the token manually. Laravel will validate it and log boarding.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 18),
              _QrScannerCard(
                controller: _scannerController,
                isValidating: _isValidating,
                isPaused: _scannerPaused,
                message: _scannerMessage,
                onDetect: _handleScan,
                onResume: _resumeScanner,
              ),
              const SizedBox(height: 16),
              _QrInputCard(
                controller: _tokenController,
                isValidating: _isValidating,
                onValidate: () => _validateQrToken(),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                _StatusCard(
                  icon: Icons.error_outline,
                  color: Colors.red,
                  title: 'QR validation failed',
                  message: _errorMessage!,
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 16),
                _SuccessResultCard(result: _result!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DriverQrValidationResult {
  const DriverQrValidationResult({
    required this.message,
    required this.boardingLog,
    required this.closedWaitingStateId,
  });

  final String message;
  final DriverBoardingValidationLog? boardingLog;
  final int? closedWaitingStateId;

  factory DriverQrValidationResult.fromJson(Map<String, dynamic> json) {
    final data = _asMap(json['data']);
    return DriverQrValidationResult(
      message: _string(
        json['message'],
        'QR token validated and boarding logged successfully.',
      ),
      boardingLog: _optionalMap(
        data['boarding_log'],
        DriverBoardingValidationLog.fromJson,
      ),
      closedWaitingStateId: _nullableInt(data['closed_waiting_state_id']),
    );
  }
}

class DriverBoardingValidationLog {
  const DriverBoardingValidationLog({
    required this.studentName,
    required this.pickupPointName,
    required this.boardedAt,
    required this.boardingStatus,
    required this.scanSource,
  });

  final String studentName;
  final String pickupPointName;
  final String boardedAt;
  final String boardingStatus;
  final String scanSource;

  factory DriverBoardingValidationLog.fromJson(Map<String, dynamic> json) {
    return DriverBoardingValidationLog(
      studentName: _string(json['student_name'], 'Student'),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
      boardedAt: _string(json['boarded_at'], 'N/A'),
      boardingStatus: _string(json['boarding_status'], 'Boarded'),
      scanSource: _string(json['scan_source'], 'qr'),
    );
  }
}

class _QrScannerCard extends StatelessWidget {
  const _QrScannerCard({
    required this.controller,
    required this.isValidating,
    required this.isPaused,
    required this.message,
    required this.onDetect,
    required this.onResume,
  });

  final MobileScannerController controller;
  final bool isValidating;
  final bool isPaused;
  final String? message;
  final void Function(BarcodeCapture capture) onDetect;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.camera_alt_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Camera Scanner',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (isValidating)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 1.2,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: controller,
                      onDetect: onDetect,
                      errorBuilder: (context, error) {
                        return _ScannerFallback(
                          message: _scannerErrorMessage(error),
                        );
                      },
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.85),
                          width: 3,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    if (isPaused)
                      Container(
                        color: Colors.black.withValues(alpha: 0.58),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.pause_circle_outline,
                              color: Colors.white,
                              size: 36,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              message ?? 'Scanner paused.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              message ?? 'Point the camera at the student QR code.',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            if (isPaused && !isValidating) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onResume,
                  icon: const Icon(Icons.qr_code_scanner_outlined),
                  label: const Text('Scan Again'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ScannerFallback extends StatelessWidget {
  const _ScannerFallback({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black87,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.videocam_off_outlined,
            color: Colors.white,
            size: 36,
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 8),
          const Text(
            'Manual token input is still available below.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _QrInputCard extends StatelessWidget {
  const _QrInputCard({
    required this.controller,
    required this.isValidating,
    required this.onValidate,
  });

  final TextEditingController controller;
  final bool isValidating;
  final VoidCallback onValidate;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_scanner_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'QR Token',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              enabled: !isValidating,
              minLines: 3,
              maxLines: 5,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Student QR Token',
                hintText: 'Paste the 64-character QR token',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Manual token input is available as fallback. This screen already uses the same Laravel QR validation flow.',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: isValidating ? null : onValidate,
                icon: isValidating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_outlined),
                label: Text(isValidating ? 'Validating...' : 'Validate QR'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuccessResultCard extends StatelessWidget {
  const _SuccessResultCard({required this.result});

  final DriverQrValidationResult result;

  @override
  Widget build(BuildContext context) {
    final log = result.boardingLog;

    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_outline, color: Colors.green.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Boarding Confirmed',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(result.message),
            if (log != null) ...[
              const SizedBox(height: 14),
              _InfoRow(label: 'Student', value: log.studentName),
              _InfoRow(label: 'Pickup', value: log.pickupPointName),
              _InfoRow(label: 'Boarded At', value: log.boardedAt),
              _InfoRow(label: 'Status', value: log.boardingStatus),
              _InfoRow(label: 'Source', value: _label(log.scanSource)),
            ],
            if (result.closedWaitingStateId != null) ...[
              const SizedBox(height: 6),
              _StatusCard(
                icon: Icons.front_hand_outlined,
                color: Colors.green,
                title: 'Request closed',
                message: 'The active student waiting state was closed.',
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Back to Dashboard'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(message),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(value.isEmpty ? 'N/A' : value)),
        ],
      ),
    );
  }
}

class DriverQrValidationException implements Exception {
  const DriverQrValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

Map<String, dynamic> _asMap(Object? value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

T? _optionalMap<T>(Object? value, T Function(Map<String, dynamic>) mapper) {
  if (value is Map<String, dynamic>) {
    return mapper(value);
  }

  return null;
}

String _string(Object? value, [String fallback = '']) {
  if (value == null) {
    return fallback;
  }

  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

String _label(String value) {
  if (value.isEmpty) {
    return value;
  }

  return value
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.isNotEmpty)
      .map((part) => part[0].toUpperCase() + part.substring(1).toLowerCase())
      .join(' ');
}

String _scannerErrorMessage(MobileScannerException exception) {
  return switch (exception.errorCode) {
    MobileScannerErrorCode.permissionDenied =>
      'Camera permission was denied. Allow camera access or use manual token input.',
    MobileScannerErrorCode.unsupported =>
      'Camera scanning is not supported on this device. Use manual token input.',
    _ => 'Unable to start the camera scanner. Use manual token input below.',
  };
}

int? _nullableInt(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is int) {
    return value;
  }

  return int.tryParse(value.toString());
}
