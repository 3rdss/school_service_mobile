import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';

class StudentQrScreen extends StatefulWidget {
  const StudentQrScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final ApiClient apiClient;

  @override
  State<StudentQrScreen> createState() => _StudentQrScreenState();
}

class _StudentQrScreenState extends State<StudentQrScreen> {
  StudentQrData? _qrData;
  String? _errorMessage;
  bool _isLoading = true;
  bool _isRefreshing = false;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _loadQrToken();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _qrData?.activeQrToken != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<StudentQrData> _fetchQrToken() async {
    final response = await widget.apiClient.get(
      '/student/qr-token',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw StudentQrException(response.message);
    }

    return StudentQrData.fromJson(response.body);
  }

  Future<void> _loadQrToken() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final data = await _fetchQrToken();
      if (!mounted) {
        return;
      }

      setState(() {
        _qrData = data;
        _isLoading = false;
      });
    } on StudentQrException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = 'Unable to load your QR token right now.';
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshQrToken() async {
    if (_isRefreshing) {
      return;
    }

    setState(() {
      _isRefreshing = true;
      _errorMessage = null;
    });

    try {
      final response = await widget.apiClient.post(
        '/student/qr-token/refresh',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentQrException(response.message);
      }

      final data = StudentQrData.fromJson(response.body);
      if (!mounted) {
        return;
      }

      setState(() => _qrData = data);
      _showMessage(response.message);
    } on StudentQrException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _errorMessage = exception.message);
      _showMessage(exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      const message = 'Unable to refresh your QR token right now.';
      setState(() => _errorMessage = message);
      _showMessage(message);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final data = _qrData;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Student QR Boarding'),
        actions: [
          IconButton(
            tooltip: 'Reload QR',
            onPressed: _isLoading || _isRefreshing ? null : _loadQrToken,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading && data == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _loadQrToken,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(20),
                  children: [
                    _QrHeader(data: data),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 16),
                      _QrMessageCard(
                        icon: Icons.error_outline,
                        message: _errorMessage!,
                        color: Colors.red,
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (data == null)
                      _QrErrorState(onRetry: _loadQrToken)
                    else if (data.activeQrToken != null)
                      _ActiveQrCard(
                        token: data.activeQrToken!,
                        isRefreshing: _isRefreshing,
                        onRefresh: _refreshQrToken,
                      )
                    else if (!data.canGenerate)
                      _QrMessageCard(
                        icon: Icons.info_outline,
                        message: data.message.isEmpty
                            ? 'Only approved students can generate QR tokens.'
                            : data.message,
                        color: Colors.orange,
                      )
                    else if (data.activeQrToken == null)
                      _QrEmptyState(
                        isRefreshing: _isRefreshing,
                        onGenerate: _refreshQrToken,
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class StudentQrData {
  const StudentQrData({
    required this.canGenerate,
    required this.message,
    required this.student,
    required this.activeQrToken,
  });

  final bool canGenerate;
  final String message;
  final StudentQrSummary student;
  final StudentQrToken? activeQrToken;

  factory StudentQrData.fromJson(Map<String, dynamic> json) {
    final activeQrToken = _optionalMap(
      json['active_qr_token'],
      StudentQrToken.fromJson,
    );

    return StudentQrData(
      canGenerate: json['can_generate'] == true || activeQrToken != null,
      message: _string(json['message']),
      student: StudentQrSummary.fromJson(_asMap(json['student'])),
      activeQrToken: activeQrToken,
    );
  }
}

class StudentQrSummary {
  const StudentQrSummary({
    required this.fullName,
    required this.studentIdNumber,
    required this.approvalStatus,
    required this.isApproved,
  });

  final String fullName;
  final String studentIdNumber;
  final String approvalStatus;
  final bool isApproved;

  factory StudentQrSummary.fromJson(Map<String, dynamic> json) {
    return StudentQrSummary(
      fullName: _string(json['full_name'], 'Student'),
      studentIdNumber: _string(json['student_id_number'], 'N/A'),
      approvalStatus: _string(json['approval_status'], 'unknown'),
      isApproved: json['is_approved'] == true,
    );
  }
}

class StudentQrToken {
  const StudentQrToken({
    required this.id,
    required this.token,
    required this.expiresAt,
    required this.expiresInSeconds,
    required this.isActive,
  });

  final int id;
  final String token;
  final DateTime? expiresAt;
  final int expiresInSeconds;
  final bool isActive;

  factory StudentQrToken.fromJson(Map<String, dynamic> json) {
    final expiresAtText = _string(json['expires_at']);

    return StudentQrToken(
      id: _int(json['id']),
      token: _string(json['token']),
      expiresAt: expiresAtText.isEmpty
          ? null
          : DateTime.tryParse(expiresAtText),
      expiresInSeconds: _int(json['expires_in_seconds']),
      isActive: json['is_active'] == true,
    );
  }

  Duration get remaining {
    final expiry = expiresAt;
    if (expiry == null) {
      return Duration(seconds: expiresInSeconds);
    }

    final remaining = expiry.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  bool get isExpired => remaining == Duration.zero;

  String get remainingLabel {
    if (isExpired) {
      return 'Expired';
    }

    final totalSeconds = remaining.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String get expiresAtLabel {
    final expiry = expiresAt;
    if (expiry == null) {
      return 'N/A';
    }

    final local = expiry.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} $hour:$minute:$second $period';
  }
}

class _QrHeader extends StatelessWidget {
  const _QrHeader({required this.data});

  final StudentQrData? data;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Student QR Boarding',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Show this QR code to the driver for boarding validation.',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        if (data != null) ...[
          const SizedBox(height: 12),
          Text('Student: ${data!.student.fullName}'),
          Text('Student ID: ${data!.student.studentIdNumber}'),
          Text('Approval: ${data!.student.approvalStatus}'),
        ],
      ],
    );
  }
}

class _ActiveQrCard extends StatelessWidget {
  const _ActiveQrCard({
    required this.token,
    required this.isRefreshing,
    required this.onRefresh,
  });

  final StudentQrToken token;
  final bool isRefreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: QrImageView(
                    data: token.token,
                    version: QrVersions.auto,
                    size: 230,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _QrDetailRow(
              label: 'Token Status',
              value: token.isExpired ? 'Expired' : 'Active',
            ),
            _QrDetailRow(label: 'Expires At', value: token.expiresAtLabel),
            _QrDetailRow(label: 'Time Remaining', value: token.remainingLabel),
            const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'QR Token',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(token.token),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _GenerateButton(isRefreshing: isRefreshing, onPressed: onRefresh),
          ],
        ),
      ),
    );
  }
}

class _QrEmptyState extends StatelessWidget {
  const _QrEmptyState({required this.isRefreshing, required this.onGenerate});

  final bool isRefreshing;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    return _QrMessageCard(
      icon: Icons.qr_code_2,
      message:
          'No active QR token yet. Generate a fresh token when you are ready for boarding validation.',
      color: Colors.green,
      action: FilledButton.icon(
        onPressed: isRefreshing ? null : onGenerate,
        icon: isRefreshing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        label: Text(isRefreshing ? 'Generating...' : 'Generate QR Token'),
      ),
    );
  }
}

class _QrErrorState extends StatelessWidget {
  const _QrErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _QrMessageCard(
      icon: Icons.error_outline,
      message: 'Unable to load QR data.',
      color: Colors.red,
      action: FilledButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh),
        label: const Text('Try Again'),
      ),
    );
  }
}

class _QrMessageCard extends StatelessWidget {
  const _QrMessageCard({
    required this.icon,
    required this.message,
    required this.color,
    this.action,
  });

  final IconData icon;
  final String message;
  final MaterialColor color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color.shade700),
                const SizedBox(width: 12),
                Expanded(child: Text(message)),
              ],
            ),
            if (action != null) ...[const SizedBox(height: 14), action!],
          ],
        ),
      ),
    );
  }
}

class _GenerateButton extends StatelessWidget {
  const _GenerateButton({required this.isRefreshing, required this.onPressed});

  final bool isRefreshing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: isRefreshing ? null : onPressed,
      icon: isRefreshing
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      label: Text(
        isRefreshing ? 'Refreshing...' : 'Generate / Refresh QR Token',
      ),
    );
  }
}

class _QrDetailRow extends StatelessWidget {
  const _QrDetailRow({required this.label, required this.value});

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
            width: 124,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

class StudentQrException implements Exception {
  const StudentQrException(this.message);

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

int _int(Object? value) {
  if (value is int) {
    return value;
  }

  return int.tryParse(value?.toString() ?? '') ?? 0;
}
