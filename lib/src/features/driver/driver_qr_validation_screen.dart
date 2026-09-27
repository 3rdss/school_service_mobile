import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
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
    autoStart: false,
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  DriverQrBoardingPreview? _preview;
  DriverQrValidationResult? _result;
  String? _errorMessage;
  bool _isValidating = false;
  bool _isConfirming = false;
  bool _scannerPaused = true;
  bool _scannerStarted = false;
  bool _cameraPermissionDenied = false;
  bool _qrSheetOpen = false;
  String? _scannerMessage =
      'Select Enable Camera & Start Scanner to request camera access.';
  String? _pendingToken;
  String _pendingScanSource = 'manual';

  @override
  void dispose() {
    _scannerController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _previewQrToken({
    String? scannedToken,
    String? scanSource,
  }) async {
    final token = (scannedToken ?? _tokenController.text).trim();
    final source = scanSource ?? (scannedToken == null ? 'manual' : 'qr');
    if (token.isEmpty) {
      setState(() {
        _errorMessage = 'Enter or scan a QR token first.';
        _preview = null;
        _result = null;
      });
      return;
    }

    if (token.length != 64) {
      setState(() {
        _errorMessage = 'QR token should be 64 characters.';
        _preview = null;
        _result = null;
      });
      return;
    }

    await _pauseScanner('Scanner paused while Laravel verifies the QR.');

    setState(() {
      _isValidating = true;
      _errorMessage = null;
      _preview = null;
      _result = null;
      _pendingToken = token;
      _pendingScanSource = source;
    });

    try {
      final response = await widget.apiClient.post(
        '/driver/qr-validation/preview',
        token: widget.session.token,
        body: {'qr_token': token, 'scan_source': source},
      );

      if (!response.isOk) {
        throw DriverQrValidationException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _preview = DriverQrBoardingPreview.fromJson(response.body);
        _scannerMessage = 'Review the student details before confirming.';
      });
      _showQrFlowSheet();
    } on DriverQrValidationException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.message;
        _scannerMessage = 'Validation failed. You can scan again.';
        _pendingToken = null;
      });
      await _showQrFailureDialog(exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage =
            'Unable to validate the QR token. Please check the API connection.';
        _scannerMessage = 'Validation failed. You can scan again.';
        _pendingToken = null;
      });
      await _showQrFailureDialog(_errorMessage!);
    } finally {
      if (mounted) {
        setState(() => _isValidating = false);
      }
    }
  }

  Future<void> _confirmBoarding() async {
    final token = _pendingToken;
    if (token == null || _preview == null || _isConfirming) {
      return;
    }

    setState(() {
      _isConfirming = true;
      _errorMessage = null;
    });

    try {
      final response = await widget.apiClient.post(
        '/driver/qr-validation',
        token: widget.session.token,
        body: {'qr_token': token, 'scan_source': _pendingScanSource},
      );

      if (!response.isOk) {
        throw DriverQrValidationException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _result = DriverQrValidationResult.fromJson(response.body);
        _preview = null;
        _tokenController.clear();
        _pendingToken = null;
        _scannerMessage = 'Boarding confirmed. Tap Scan Next when ready.';
      });
    } on DriverQrValidationException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.message;
        _scannerMessage = 'Confirmation failed. Review or scan again.';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage =
            'Unable to confirm boarding. Please check the API connection.';
        _scannerMessage = 'Confirmation failed. Review or scan again.';
      });
    } finally {
      if (mounted) {
        setState(() => _isConfirming = false);
      }
    }
  }

  Future<void> _cancelPreview() async {
    setState(() {
      _preview = null;
      _pendingToken = null;
      _errorMessage = null;
      _scannerMessage = 'Point the camera at the student QR code.';
    });
    await _resumeScanner();
  }

  Future<void> _scanNext() async {
    setState(() {
      _preview = null;
      _result = null;
      _errorMessage = null;
      _pendingToken = null;
      _pendingScanSource = 'manual';
      _tokenController.clear();
      _scannerMessage = 'Point the camera at the student QR code.';
    });
    await _resumeScanner();
  }

  Future<void> _pauseScanner(String message) async {
    try {
      await _scannerController.stop();
    } catch (_) {
      // The scanner may already be stopped by the platform.
    }

    if (mounted) {
      setState(() {
        _scannerPaused = true;
        _scannerStarted = false;
        _scannerMessage = message;
      });
    }
  }

  Future<void> _startScanner() async {
    setState(() {
      _scannerMessage = 'Requesting camera permission...';
      _errorMessage = null;
      _cameraPermissionDenied = false;
    });

    try {
      await _scannerController.start();
      if (!mounted) {
        return;
      }
      setState(() {
        _scannerPaused = false;
        _scannerStarted = true;
        _scannerMessage = 'Point the camera at the student QR code.';
      });
    } on MobileScannerException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _scannerPaused = true;
        _scannerStarted = false;
        _cameraPermissionDenied =
            exception.errorCode == MobileScannerErrorCode.permissionDenied;
        _scannerMessage = driverQrScannerErrorMessage(exception);
      });
    }
  }

  Future<void> _openCameraSettings() async {
    final opened = await Geolocator.openAppSettings();
    if (!mounted) {
      return;
    }

    setState(() {
      _scannerMessage = opened
          ? 'After allowing Camera in App settings, return here and select Try Camera Again.'
          : 'Open this app in your phone settings, allow Camera, then select Try Camera Again.';
    });
  }

  Future<void> _resumeScanner() => _startScanner();

  Future<void> _handleScan(BarcodeCapture capture) async {
    if (_isValidating ||
        _isConfirming ||
        _scannerPaused ||
        _preview != null ||
        _result != null) {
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
    await _boardScannedQrToken(token);
  }

  Future<void> _boardScannedQrToken(String token) async {
    if (token.length != 64) {
      setState(() {
        _errorMessage = 'QR token should be 64 characters.';
        _scannerMessage = 'Invalid QR. You can scan again.';
      });
      return;
    }

    await _pauseScanner('QR detected. Recording boarding...');
    setState(() {
      _isConfirming = true;
      _errorMessage = null;
      _preview = null;
      _result = null;
      _pendingToken = token;
      _pendingScanSource = 'qr';
    });
    try {
      final response = await widget.apiClient.post(
        '/driver/qr-validation',
        token: widget.session.token,
        body: {'qr_token': token, 'scan_source': 'qr'},
      );
      if (!response.isOk) throw DriverQrValidationException(response.message);
      if (!mounted) return;
      setState(() {
        _result = DriverQrValidationResult.fromJson(response.body);
        _tokenController.clear();
        _pendingToken = null;
        _scannerMessage = 'Boarding recorded. Tap Scan Next when ready.';
      });
      _showQrFlowSheet();
    } on DriverQrValidationException catch (exception) {
      if (mounted) {
        setState(() {
          _errorMessage = exception.message;
          _pendingToken = null;
          _scannerMessage = 'Boarding failed. You can scan again.';
        });
        await _showQrFailureDialog(exception.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'Unable to record boarding. Please check the API connection.';
          _pendingToken = null;
          _scannerMessage = 'Boarding failed. You can scan again.';
        });
        await _showQrFailureDialog(_errorMessage!);
      }
    } finally {
      if (mounted) setState(() => _isConfirming = false);
    }
  }

  Future<void> _showQrFailureDialog(String message) async {
    if (!mounted) return;
    final scanAgain = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('QR boarding failed'),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Scan Again'),
          ),
        ],
      ),
    );

    if (scanAgain != true || !mounted) {
      return;
    }

    setState(() {
      _errorMessage = null;
      _pendingToken = null;
      _tokenController.clear();
      _scannerMessage = 'Point the camera at the student QR code.';
    });
    await _resumeScanner();
  }

  Future<void> _showQrFlowSheet() async {
    if (_qrSheetOpen || !mounted) {
      return;
    }

    setState(() => _qrSheetOpen = true);

    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return PopScope(
              canPop: false,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 16,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 14),
                        _StatusCard(
                          icon: Icons.error_outline,
                          color: Colors.red,
                          title: 'QR validation failed',
                          message: _errorMessage!,
                        ),
                      ],
                      if (_preview != null) ...[
                        const SizedBox(height: 14),
                        _ReviewPreviewCard(
                          preview: _preview!,
                          isConfirming: _isConfirming,
                          onCancel: () async {
                            Navigator.of(sheetContext).pop();
                            await _cancelPreview();
                          },
                          onConfirm: () async {
                            final confirmFuture = _confirmBoarding();
                            setSheetState(() {});
                            await confirmFuture;
                            if (sheetContext.mounted) {
                              setSheetState(() {});
                            }
                          },
                        ),
                      ] else if (_result != null) ...[
                        const SizedBox(height: 14),
                        _SuccessResultCard(
                          result: _result!,
                          onScanNext: () async {
                            Navigator.of(sheetContext).pop();
                            await _scanNext();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (mounted) {
      setState(() => _qrSheetOpen = false);
    }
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
                'A camera scan boards the student immediately. Manual token entry keeps a review step to reduce typing errors.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 18),
              _QrScannerCard(
                controller: _scannerController,
                isValidating: _isValidating || _isConfirming,
                isPaused: _scannerPaused,
                isStarted: _scannerStarted,
                permissionDenied: _cameraPermissionDenied,
                canResume: _preview == null && _result == null,
                message: _scannerMessage,
                onDetect: _handleScan,
                onStart: _startScanner,
                onOpenSettings: _openCameraSettings,
              ),
              const SizedBox(height: 16),
              _QrInputCard(
                controller: _tokenController,
                isValidating: _isValidating,
                isDisabled:
                    _isConfirming || _preview != null || _result != null,
                onValidate: () => _previewQrToken(scanSource: 'manual'),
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
    required this.confirmation,
    required this.closedWaitingStateId,
  });

  final String message;
  final DriverQrBoardingPreview? confirmation;
  final int? closedWaitingStateId;

  factory DriverQrValidationResult.fromJson(Map<String, dynamic> json) {
    final data = _asMap(json['data']);
    return DriverQrValidationResult(
      message: _string(
        json['message'],
        'QR token validated and boarding logged successfully.',
      ),
      confirmation: _optionalMap(
        data['boarding_confirmation'] ?? data['boarding_log'],
        DriverQrBoardingPreview.fromJson,
      ),
      closedWaitingStateId: _nullableInt(data['closed_waiting_state_id']),
    );
  }
}

class DriverQrBoardingPreview {
  const DriverQrBoardingPreview({
    required this.studentName,
    required this.studentIdNumber,
    required this.pickupPointName,
    required this.busName,
    required this.routeName,
    required this.tripDirectionLabel,
    required this.boardedAt,
    required this.boardingStatus,
    required this.scanSource,
    required this.boardingLogId,
  });

  final String studentName;
  final String studentIdNumber;
  final String pickupPointName;
  final String busName;
  final String routeName;
  final String tripDirectionLabel;
  final String boardedAt;
  final String boardingStatus;
  final String scanSource;
  final int? boardingLogId;

  factory DriverQrBoardingPreview.fromJson(Map<String, dynamic> json) {
    final data = _asMap(json['data']);
    final payload = data.isEmpty ? json : _asMap(data['boarding_preview']);

    return DriverQrBoardingPreview(
      studentName: _string(payload['student_name'], 'Student'),
      studentIdNumber: _string(payload['student_id_number'], 'N/A'),
      pickupPointName: _string(payload['pickup_point_name'], 'N/A'),
      busName: _string(payload['bus_name'], 'N/A'),
      routeName: _string(payload['route_name'], 'N/A'),
      tripDirectionLabel: _string(payload['trip_direction_label'], 'N/A'),
      boardedAt: _string(payload['boarded_at'], 'N/A'),
      boardingStatus: _string(payload['boarding_status'], 'Boarded'),
      scanSource: _string(payload['scan_source'], 'qr'),
      boardingLogId: _nullableInt(payload['boarding_log_id']),
    );
  }
}

class _QrScannerCard extends StatelessWidget {
  const _QrScannerCard({
    required this.controller,
    required this.isValidating,
    required this.isPaused,
    required this.isStarted,
    required this.permissionDenied,
    required this.canResume,
    required this.message,
    required this.onDetect,
    required this.onStart,
    required this.onOpenSettings,
  });

  final MobileScannerController controller;
  final bool isValidating;
  final bool isPaused;
  final bool isStarted;
  final bool permissionDenied;
  final bool canResume;
  final String? message;
  final void Function(BarcodeCapture capture) onDetect;
  final VoidCallback onStart;
  final VoidCallback onOpenSettings;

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
                          message: driverQrScannerErrorMessage(error),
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
            if ((!isStarted || isPaused) && !isValidating && canResume) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onStart,
                  icon: const Icon(Icons.qr_code_scanner_outlined),
                  label: Text(
                    permissionDenied
                        ? 'Try Camera Again'
                        : 'Enable Camera & Start Scanner',
                  ),
                ),
              ),
              if (permissionDenied) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('Open App Settings'),
                  ),
                ),
              ],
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
    required this.isDisabled,
    required this.onValidate,
  });

  final TextEditingController controller;
  final bool isValidating;
  final bool isDisabled;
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
              enabled: !isValidating && !isDisabled,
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
                onPressed: isValidating || isDisabled ? null : onValidate,
                icon: isValidating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_outlined),
                label: Text(isValidating ? 'Reviewing...' : 'Review QR'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewPreviewCard extends StatelessWidget {
  const _ReviewPreviewCard({
    required this.preview,
    required this.isConfirming,
    required this.onCancel,
    required this.onConfirm,
  });

  final DriverQrBoardingPreview preview;
  final bool isConfirming;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'QR Review',
              style: TextStyle(
                color: Colors.green.shade800,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.person_search_outlined,
                  color: Colors.green.shade800,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Confirm student identity',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _BoardingDetailRows(details: preview),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final cancelButton = OutlinedButton(
                  onPressed: isConfirming ? null : onCancel,
                  child: const Text('Cancel'),
                );
                final confirmButton = FilledButton.icon(
                  onPressed: isConfirming ? null : onConfirm,
                  icon: isConfirming
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    isConfirming ? 'Confirming...' : 'Confirm Boarding',
                  ),
                );

                if (constraints.maxWidth < 320) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      confirmButton,
                      const SizedBox(height: 10),
                      cancelButton,
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: cancelButton),
                    const SizedBox(width: 12),
                    Expanded(child: confirmButton),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SuccessResultCard extends StatelessWidget {
  const _SuccessResultCard({required this.result, required this.onScanNext});

  final DriverQrValidationResult result;
  final VoidCallback onScanNext;

  @override
  Widget build(BuildContext context) {
    final confirmation = result.confirmation;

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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Boarding Confirmed',
                        style: TextStyle(
                          color: Colors.green.shade800,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'QR verified',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(result.message),
            if (confirmation != null) ...[
              const SizedBox(height: 14),
              _BoardingDetailRows(details: confirmation),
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
                onPressed: onScanNext,
                icon: const Icon(Icons.qr_code_scanner_outlined),
                label: const Text('Scan Next'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BoardingDetailRows extends StatelessWidget {
  const _BoardingDetailRows({required this.details});

  final DriverQrBoardingPreview details;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoRow(label: 'Student', value: details.studentName),
        _InfoRow(label: 'Student ID', value: details.studentIdNumber),
        _InfoRow(label: 'Status', value: details.boardingStatus),
        _InfoRow(label: 'Pickup', value: details.pickupPointName),
        _InfoRow(label: 'Bus', value: details.busName),
        _InfoRow(label: 'Route', value: details.routeName),
        _InfoRow(label: 'Trip', value: details.tripDirectionLabel),
        _InfoRow(label: 'Time', value: details.boardedAt),
        const SizedBox(height: 4),
        Text(
          details.boardingLogId == null
              ? 'Source: ${_scanSourceLabel(details.scanSource)}'
              : 'Record #${details.boardingLogId} - Source: ${_scanSourceLabel(details.scanSource)}',
          style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
        ),
      ],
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

String _scanSourceLabel(String value) {
  final normalized = value.trim().toLowerCase().replaceAll('_', ' ');
  if (normalized == 'qr reusable' || normalized == 'reusable qr') {
    return 'Reusable QR';
  }
  if (normalized == 'qr') {
    return 'QR';
  }
  return _label(value);
}

String driverQrScannerErrorMessage(MobileScannerException exception) {
  return switch (exception.errorCode) {
    MobileScannerErrorCode.permissionDenied =>
      'Camera access is blocked. Allow Camera in this app\'s phone settings, then try again. Manual token input remains available.',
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
