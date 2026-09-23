import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';

class StudentFeedbackScreen extends StatefulWidget {
  const StudentFeedbackScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final ApiClient apiClient;

  @override
  State<StudentFeedbackScreen> createState() => _StudentFeedbackScreenState();
}

class _StudentFeedbackScreenState extends State<StudentFeedbackScreen> {
  final _formKey = GlobalKey<FormState>();
  final _subjectController = TextEditingController();
  final _messageController = TextEditingController();

  String? _category;
  List<StudentFeedbackItem> _feedbackItems = const <StudentFeedbackItem>[];
  bool _isSubmitting = false;
  bool _isLoadingHistory = true;
  bool _isRefreshingHistory = false;
  int? _dismissingFeedbackId;
  String? _successMessage;
  String? _generalError;
  String? _historyError;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void initState() {
    super.initState();
    _loadFeedbackHistory();
  }

  @override
  void dispose() {
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _loadFeedbackHistory({bool isRefresh = false}) async {
    if (isRefresh) {
      setState(() => _isRefreshingHistory = true);
    } else {
      setState(() {
        _isLoadingHistory = true;
        _historyError = null;
      });
    }

    try {
      final response = await widget.apiClient.get(
        '/student/feedback',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentFeedbackException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _feedbackItems = _feedbackList(response.body);
        _historyError = null;
      });
    } on StudentFeedbackException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _historyError = exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _historyError = 'Unable to load feedback updates right now.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingHistory = false;
          _isRefreshingHistory = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();

    setState(() {
      _successMessage = null;
      _generalError = null;
      _fieldErrors = const <String, String>{};
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final response = await widget.apiClient.post(
        '/student/feedback',
        token: widget.session.token,
        body: {
          'category': _category,
          'subject': _subjectController.text.trim(),
          'message': _messageController.text.trim(),
        },
      );

      if (response.isOk) {
        _formKey.currentState?.reset();
        _subjectController.clear();
        _messageController.clear();

        setState(() {
          _category = null;
          _successMessage = response.message;
          _generalError = null;
          _fieldErrors = const <String, String>{};
        });
        await _loadFeedbackHistory(isRefresh: true);
        return;
      }

      setState(() {
        _fieldErrors = _validationErrors(response.body);
        _generalError = _fieldErrors.isEmpty
            ? response.message
            : 'Please check the highlighted fields.';
      });
    } on ApiClientException catch (_) {
      setState(() {
        _generalError =
            'Unable to reach the API server. Please check your connection.';
      });
    } catch (_) {
      setState(() {
        _generalError = 'Unable to submit feedback right now.';
      });
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _dismissFeedback(StudentFeedbackItem feedback) async {
    if (_dismissingFeedbackId != null) {
      return;
    }

    setState(() => _dismissingFeedbackId = feedback.id);

    try {
      final response = await widget.apiClient.post(
        '/student/feedback/${feedback.id}/dismiss',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentFeedbackException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _feedbackItems = _feedbackItems
            .where((item) => item.id != feedback.id)
            .toList(growable: false);
      });

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(response.message)));
    } on StudentFeedbackException catch (exception) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(exception.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Unable to hide this update right now.'),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _dismissingFeedbackId = null);
      }
    }
  }

  Map<String, String> _validationErrors(Map<String, dynamic> body) {
    final errors = body['errors'];
    if (errors is! Map) {
      return const <String, String>{};
    }

    return errors.map((key, value) {
      final message = value is List && value.isNotEmpty
          ? value.first.toString()
          : value.toString();
      return MapEntry(key.toString(), message);
    });
  }

  String? _requiredText(String? value, String message) {
    return value == null || value.trim().isEmpty ? message : null;
  }

  String? _limitedText(String? value, int maxLength, String fieldName) {
    final required = _requiredText(value, '$fieldName is required.');
    if (required != null) {
      return required;
    }

    return value!.trim().length > maxLength
        ? '$fieldName must not be greater than $maxLength characters.'
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Feedback / Reports')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _loadFeedbackHistory(isRefresh: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Send reports or service suggestions to your school service admins.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 16),
              _StatusMessage(
                successMessage: _successMessage,
                errorMessage: _generalError,
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.feedback_outlined,
                              size: 20,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Feedback',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            const _LimitBadge(),
                          ],
                        ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          initialValue: _category,
                          decoration: InputDecoration(
                            labelText: 'Category',
                            prefixIcon: const Icon(Icons.category_outlined),
                            errorText: _fieldErrors['category'],
                          ),
                          hint: const Text('Select Category'),
                          items: const [
                            DropdownMenuItem(
                              value: 'bus_delay',
                              child: Text('Bus Delay'),
                            ),
                            DropdownMenuItem(
                              value: 'driver_behavior',
                              child: Text('Driver Behavior'),
                            ),
                            DropdownMenuItem(
                              value: 'safety_concern',
                              child: Text('Safety Concern'),
                            ),
                            DropdownMenuItem(
                              value: 'service_suggestion',
                              child: Text('Service Suggestion'),
                            ),
                            DropdownMenuItem(
                              value: 'other',
                              child: Text('Other'),
                            ),
                          ],
                          onChanged: _isSubmitting
                              ? null
                              : (value) => setState(() => _category = value),
                          validator: (value) =>
                              value == null ? 'Category is required.' : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _subjectController,
                          enabled: !_isSubmitting,
                          maxLength: 255,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: 'Subject',
                            hintText: 'Short title',
                            prefixIcon: const Icon(Icons.subject_outlined),
                            errorText: _fieldErrors['subject'],
                            counterText: '',
                          ),
                          validator: (value) =>
                              _limitedText(value, 255, 'Subject'),
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _messageController,
                          enabled: !_isSubmitting,
                          minLines: 4,
                          maxLines: 7,
                          maxLength: 3000,
                          textInputAction: TextInputAction.newline,
                          decoration: InputDecoration(
                            labelText: 'Details',
                            hintText:
                                'Write your feedback or report details here...',
                            prefixIcon: const Icon(Icons.notes_outlined),
                            errorText: _fieldErrors['message'],
                            alignLabelWithHint: true,
                          ),
                          validator: (value) =>
                              _limitedText(value, 3000, 'Details'),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _isSubmitting ? null : _submit,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_outlined),
                          label: Text(
                            _isSubmitting ? 'Submitting...' : 'Submit Feedback',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _FeedbackHistoryCard(
                items: _feedbackItems,
                isLoading: _isLoadingHistory,
                isRefreshing: _isRefreshingHistory,
                errorMessage: _historyError,
                dismissingFeedbackId: _dismissingFeedbackId,
                onRefresh: () => _loadFeedbackHistory(isRefresh: true),
                onDismiss: _dismissFeedback,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StudentFeedbackItem {
  const StudentFeedbackItem({
    required this.id,
    required this.category,
    required this.categoryLabel,
    required this.subject,
    required this.message,
    required this.status,
    required this.statusLabel,
    required this.submittedAtLabel,
    required this.updatedAtLabel,
  });

  final int id;
  final String category;
  final String categoryLabel;
  final String subject;
  final String message;
  final String status;
  final String statusLabel;
  final String submittedAtLabel;
  final String updatedAtLabel;

  factory StudentFeedbackItem.fromJson(Map<String, dynamic> json) {
    return StudentFeedbackItem(
      id: _int(json['id']),
      category: _string(json['category']),
      categoryLabel: _string(json['category_label'], 'Feedback'),
      subject: _string(json['subject'], 'Untitled feedback'),
      message: _string(json['message']),
      status: _string(json['status'], 'submitted'),
      statusLabel: _string(json['status_label'], 'Submitted'),
      submittedAtLabel: _string(json['submitted_at_label'], 'N/A'),
      updatedAtLabel: _string(json['updated_at_label'], 'N/A'),
    );
  }
}

class _FeedbackHistoryCard extends StatelessWidget {
  const _FeedbackHistoryCard({
    required this.items,
    required this.isLoading,
    required this.isRefreshing,
    required this.errorMessage,
    required this.dismissingFeedbackId,
    required this.onRefresh,
    required this.onDismiss,
  });

  final List<StudentFeedbackItem> items;
  final bool isLoading;
  final bool isRefreshing;
  final String? errorMessage;
  final int? dismissingFeedbackId;
  final VoidCallback onRefresh;
  final ValueChanged<StudentFeedbackItem> onDismiss;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.history_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Latest Report Updates',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: isLoading || isRefreshing ? null : onRefresh,
                  icon: isRefreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (isLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (errorMessage != null)
              _InlineStateMessage(
                icon: Icons.error_outline,
                message: errorMessage!,
                actionLabel: 'Try again',
                onAction: onRefresh,
              )
            else if (items.isEmpty)
              const _InlineStateMessage(
                icon: Icons.mark_chat_unread_outlined,
                message:
                    'No recent feedback yet. Submitted reports and status updates will appear here.',
              )
            else
              for (final item in items) ...[
                _FeedbackHistoryItem(
                  item: item,
                  isDismissing: dismissingFeedbackId == item.id,
                  onDismiss: () => onDismiss(item),
                ),
                if (item != items.last) const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    );
  }
}

class _FeedbackHistoryItem extends StatelessWidget {
  const _FeedbackHistoryItem({
    required this.item,
    required this.isDismissing,
    required this.onDismiss,
  });

  final StudentFeedbackItem item;
  final bool isDismissing;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade200),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.subject,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _StatusBadge(
                        status: item.status,
                        label: item.statusLabel,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${item.categoryLabel}\nSubmitted: ${item.submittedAtLabel}\nUpdated: ${item.updatedAtLabel}',
                    style: TextStyle(color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 8),
                  Text(item.message),
                ],
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Hide update',
              onPressed: isDismissing ? null : onDismiss,
              icon: isDismissing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, required this.label});

  final String status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'in_progress' => Colors.blue,
      'resolved' => Colors.green,
      'dismissed' => Colors.red,
      _ => Colors.grey,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.shade50,
        border: Border.all(color: color.shade200),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            color: color.shade800,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _InlineStateMessage extends StatelessWidget {
  const _InlineStateMessage({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        border: Border.all(color: Colors.grey.shade200),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, color: Colors.grey.shade700),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 8),
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage({this.successMessage, this.errorMessage});

  final String? successMessage;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final success = successMessage;
    final error = errorMessage;
    final message = success ?? error;

    if (message == null || message.isEmpty) {
      return const SizedBox.shrink();
    }

    final isSuccess = success != null;
    final color = isSuccess ? Colors.green : Colors.red;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.shade50,
          border: Border.all(color: color.shade100),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isSuccess ? Icons.check_circle_outline : Icons.error_outline,
                color: color.shade700,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(message, style: TextStyle(color: color.shade900)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LimitBadge extends StatelessWidget {
  const _LimitBadge();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(999),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          'Max 2 per day',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
        ),
      ),
    );
  }
}

class StudentFeedbackException implements Exception {
  const StudentFeedbackException(this.message);

  final String message;

  @override
  String toString() => message;
}

List<StudentFeedbackItem> _feedbackList(Map<String, dynamic> body) {
  final data = body['data'];
  final feedback = data is Map<String, dynamic> ? data['feedback'] : null;
  if (feedback is! List) {
    return const <StudentFeedbackItem>[];
  }

  return feedback
      .whereType<Map<String, dynamic>>()
      .map(StudentFeedbackItem.fromJson)
      .toList(growable: false);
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
