import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';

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
  bool _isSavingReusable = false;
  bool _showReusableQr = false;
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

  Future<void> _replaceDynamicQr() async {
    final activeToken = _qrData?.activeQrToken;
    if (activeToken != null && !activeToken.isExpired) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace Dynamic QR?'),
          content: const Text(
            'Your current Dynamic QR will stop working immediately.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Get New QR'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) {
        return;
      }
    }

    await _refreshQrToken();
  }

  Future<void> _saveReusableQr({required bool replace}) async {
    if (_isSavingReusable) {
      return;
    }

    if (replace) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace reusable QR?'),
          content: const Text(
            'The previous reusable QR will stop working immediately.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Replace'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) {
        return;
      }
    }

    setState(() {
      _isSavingReusable = true;
      _errorMessage = null;
    });

    try {
      final response = await widget.apiClient.post(
        replace
            ? '/student/qr-token/reusable/replace'
            : '/student/qr-token/reusable',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentQrException(response.message);
      }

      if (!mounted) {
        return;
      }

      var updatedData = StudentQrData.fromJson(response.body);
      final returnedCredential = updatedData.reusableQrCredential;
      if (returnedCredential == null ||
          returnedCredential.token.isEmpty ||
          !returnedCredential.isActive) {
        updatedData = await _fetchQrToken();
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _qrData = updatedData;
        _showReusableQr = true;
      });
      _showMessage(response.message);
    } on StudentQrException catch (exception) {
      if (mounted) {
        setState(() => _errorMessage = exception.message);
        _showMessage(exception.message);
      }
    } catch (_) {
      const message = 'Unable to save your reusable QR right now.';
      if (mounted) {
        setState(() => _errorMessage = message);
        _showMessage(message);
      }
    } finally {
      if (mounted) {
        setState(() => _isSavingReusable = false);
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
        title: const Text('My Boarding QR'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Reload QR',
            onPressed: _isLoading || _isRefreshing ? null : _loadQrToken,
            icon: UtilityRefreshIcon(isRefreshing: _isLoading || _isRefreshing),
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
                    else if (!data.canGenerate)
                      _QrMessageCard(
                        icon: Icons.info_outline,
                        message: data.message.isEmpty
                            ? 'Only approved students can generate QR tokens.'
                            : data.message,
                        color: Colors.orange,
                      )
                    else ...[
                      _QrModeSelector(
                        showReusable: _showReusableQr,
                        onChanged: (value) {
                          setState(() => _showReusableQr = value);
                        },
                      ),
                      const SizedBox(height: 16),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        child: _showReusableQr
                            ? Column(
                                key: const ValueKey('reusable-qr-panel'),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _QrSectionTitle(
                                    title: 'Reusable QR',
                                    badge: 'Connectivity Backup',
                                    description:
                                        'Keep this QR for future trips. It can board you only once per active trip.',
                                  ),
                                  const SizedBox(height: 10),
                                  _ReusableQrCard(
                                    credential: data.reusableQrCredential,
                                    isSaving: _isSavingReusable,
                                    onGenerate: () =>
                                        _saveReusableQr(replace: false),
                                    onReplace: () =>
                                        _saveReusableQr(replace: true),
                                  ),
                                ],
                              )
                            : Column(
                                key: const ValueKey('dynamic-qr-panel'),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _QrSectionTitle(
                                    title: 'Dynamic QR',
                                    badge: 'Recommended',
                                    description:
                                        'Generated for one boarding attempt and expires in 2 minutes.',
                                  ),
                                  const SizedBox(height: 10),
                                  if (data.activeQrToken != null)
                                    _ActiveQrCard(
                                      token: data.activeQrToken!,
                                      isRefreshing: _isRefreshing,
                                      onRefresh: _replaceDynamicQr,
                                    )
                                  else
                                    _QrEmptyState(
                                      isRefreshing: _isRefreshing,
                                      onGenerate: _refreshQrToken,
                                    ),
                                ],
                              ),
                      ),
                    ],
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
    required this.reusableQrCredential,
  });

  final bool canGenerate;
  final String message;
  final StudentQrSummary student;
  final StudentQrToken? activeQrToken;
  final StudentReusableQrCredential? reusableQrCredential;

  factory StudentQrData.fromJson(Map<String, dynamic> json) {
    final activeQrToken = _optionalMap(
      json['active_qr_token'],
      StudentQrToken.fromJson,
    );
    final reusableQrCredential = _optionalMap(
      json['reusable_qr_credential'],
      StudentReusableQrCredential.fromJson,
    );

    return StudentQrData(
      canGenerate:
          json['can_generate'] == true ||
          activeQrToken != null ||
          reusableQrCredential != null,
      message: _string(json['message']),
      student: StudentQrSummary.fromJson(_asMap(json['student'])),
      activeQrToken: activeQrToken,
      reusableQrCredential: reusableQrCredential,
    );
  }
}

class StudentReusableQrCredential {
  const StudentReusableQrCredential({
    required this.id,
    required this.token,
    required this.isActive,
    required this.generatedAt,
  });

  final int id;
  final String token;
  final bool isActive;
  final DateTime? generatedAt;

  factory StudentReusableQrCredential.fromJson(Map<String, dynamic> json) {
    return StudentReusableQrCredential(
      id: _int(json['id']),
      token: _string(json['token']),
      isActive: json['is_active'] == true,
      generatedAt: DateTime.tryParse(_string(json['generated_at'])),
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
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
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
          'Ready for boarding',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Show this QR code to the driver for boarding validation.',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        if (data != null) ...[
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFEAF4EE),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.green.shade100),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.school_outlined, color: Color(0xFF146236)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data!.student.fullName,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text('Student ID: ${data!.student.studentIdNumber}'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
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
    if (token.isExpired) {
      return _QrMessageCard(
        icon: Icons.timer_off_outlined,
        message: 'This Dynamic QR has expired. Get a new one before boarding.',
        color: Colors.orange,
        action: _GenerateButton(
          isRefreshing: isRefreshing,
          onPressed: onRefresh,
          label: 'Get New QR',
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _QrCodePanel(data: token.token),
            const SizedBox(height: 16),
            _QrDetailRow(label: 'Valid Until', value: token.expiresAtLabel),
            _QrDetailRow(label: 'Time Remaining', value: token.remainingLabel),
            const SizedBox(height: 16),
            _GenerateButton(
              isRefreshing: isRefreshing,
              onPressed: onRefresh,
              label: 'Get New QR',
            ),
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

class _QrSectionTitle extends StatelessWidget {
  const _QrSectionTitle({
    required this.title,
    required this.badge,
    required this.description,
  });

  final String title;
  final String badge;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            Chip(label: Text(badge), visualDensity: VisualDensity.compact),
          ],
        ),
        const SizedBox(height: 4),
        Text(description, style: TextStyle(color: Colors.grey.shade700)),
      ],
    );
  }
}

class _QrModeSelector extends StatelessWidget {
  const _QrModeSelector({required this.showReusable, required this.onChanged});

  final bool showReusable;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<bool>(
        segments: const [
          ButtonSegment<bool>(
            value: false,
            icon: Icon(Icons.timer_outlined),
            label: Text('Dynamic'),
          ),
          ButtonSegment<bool>(
            value: true,
            icon: Icon(Icons.qr_code_2),
            label: Text('Reusable'),
          ),
        ],
        selected: {showReusable},
        showSelectedIcon: false,
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? Colors.green.shade100
                : Colors.white;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? Colors.green.shade900
                : Colors.grey.shade800;
          }),
          textStyle: WidgetStateProperty.resolveWith((states) {
            return TextStyle(
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w800
                  : FontWeight.w600,
            );
          }),
        ),
        onSelectionChanged: (selection) => onChanged(selection.first),
      ),
    );
  }
}

class _ReusableQrCard extends StatelessWidget {
  const _ReusableQrCard({
    required this.credential,
    required this.isSaving,
    required this.onGenerate,
    required this.onReplace,
  });

  final StudentReusableQrCredential? credential;
  final bool isSaving;
  final VoidCallback onGenerate;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final currentCredential = credential;

    if (currentCredential == null) {
      return _QrMessageCard(
        icon: Icons.qr_code_2,
        message:
            'Generate this once, then save, screenshot, or print it for times when your phone has no mobile data.',
        color: Colors.orange,
        action: OutlinedButton.icon(
          onPressed: isSaving ? null : onGenerate,
          icon: isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.qr_code_2),
          label: Text(isSaving ? 'Generating...' : 'Generate Reusable QR'),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _QrCodePanel(data: currentCredential.token),
            const SizedBox(height: 12),
            const Text(
              'The Driver still verifies your account, barangay, active trip, and existing boarding record.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: isSaving ? null : onReplace,
              icon: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_lock),
              label: Text(isSaving ? 'Replacing...' : 'Replace Reusable QR'),
            ),
          ],
        ),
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
  const _GenerateButton({
    required this.isRefreshing,
    required this.onPressed,
    required this.label,
  });

  final bool isRefreshing;
  final VoidCallback onPressed;
  final String label;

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
      label: Text(isRefreshing ? 'Generating...' : label),
    );
  }
}

class _QrCodePanel extends StatelessWidget {
  const _QrCodePanel({required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.maxWidth.clamp(160.0, 230.0).toDouble();
            return Center(
              child: QrImageView(
                data: data,
                version: QrVersions.auto,
                size: size,
                backgroundColor: Colors.white,
              ),
            );
          },
        ),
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
