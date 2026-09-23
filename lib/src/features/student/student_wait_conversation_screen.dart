import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';

class StudentWaitConversationScreen extends StatefulWidget {
  const StudentWaitConversationScreen({
    super.key,
    required this.session,
    required this.waitingStateId,
    required this.busName,
    required this.pickupPointName,
    this.apiRole = 'student',
    this.title = 'Request Messages',
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final int waitingStateId;
  final String busName;
  final String pickupPointName;
  final String apiRole;
  final String title;
  final ApiClient apiClient;

  @override
  State<StudentWaitConversationScreen> createState() =>
      _StudentWaitConversationScreenState();
}

class _StudentWaitConversationScreenState
    extends State<StudentWaitConversationScreen>
    with WidgetsBindingObserver {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;
  List<WaitConversationMessage> _messages = const [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isSending = false;
  bool _isWritable = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadConversation();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _loadConversation(quietly: true),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadConversation(quietly: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadConversation({bool quietly = false}) async {
    if (_isRefreshing) {
      return;
    }

    _isRefreshing = true;
    if (!quietly && mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final response = await widget.apiClient.get(
        '/${widget.apiRole}/waiting-states/${widget.waitingStateId}/messages',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw WaitConversationException(response.message);
      }

      final request = _conversationMap(response.body['request']);
      final messages = _conversationList(
        response.body['messages'],
        WaitConversationMessage.fromJson,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _messages = messages;
        _isWritable = request['is_writable'] == true;
        _isLoading = false;
        _errorMessage = null;
      });
      _scrollToLatest();
    } on WaitConversationException catch (exception) {
      if (!mounted || quietly) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = exception.message;
      });
    } on ApiClientException catch (exception) {
      if (!mounted || quietly) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = exception.message;
      });
    } catch (_) {
      if (!mounted || quietly) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = 'Unable to load this conversation right now.';
      });
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _sendMessage() async {
    final message = _messageController.text.trim();
    if (message.isEmpty || _isSending || !_isWritable) {
      return;
    }

    setState(() => _isSending = true);
    try {
      final response = await widget.apiClient.post(
        '/${widget.apiRole}/waiting-states/${widget.waitingStateId}/messages',
        token: widget.session.token,
        body: {'message': message},
      );

      if (!response.isOk) {
        if (response.statusCode == 409) {
          await _loadConversation(quietly: true);
        }
        throw WaitConversationException(response.message);
      }

      _messageController.clear();
      await _loadConversation(quietly: true);
    } on WaitConversationException catch (exception) {
      _showMessage(exception.message);
    } on ApiClientException catch (exception) {
      _showMessage(exception.message);
    } catch (_) {
      _showMessage('Unable to send your message. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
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

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Refresh conversation',
            onPressed: _isRefreshing ? null : _loadConversation,
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshing),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _ConversationContext(
              busName: widget.busName,
              pickupPointName: widget.pickupPointName,
            ),
            Expanded(child: _buildMessages()),
            if (!_isLoading && _errorMessage == null)
              _ConversationComposer(
                controller: _messageController,
                isWritable: _isWritable,
                isSending: _isSending,
                onSend: _sendMessage,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessages() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null) {
      return _ConversationState(
        icon: Icons.error_outline,
        title: 'Messages unavailable',
        message: _errorMessage!,
        actionLabel: 'Retry',
        onAction: _loadConversation,
      );
    }

    if (_messages.isEmpty) {
      return const _ConversationState(
        icon: Icons.chat_bubble_outline,
        title: 'No messages yet',
        message: 'Messages about this Wait Request will appear here.',
      );
    }

    return RefreshIndicator(
      onRefresh: _loadConversation,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        itemCount: _messages.length,
        itemBuilder: (context, index) =>
            _MessageBubble(message: _messages[index]),
      ),
    );
  }
}

class _ConversationContext extends StatelessWidget {
  const _ConversationContext({
    required this.busName,
    required this.pickupPointName,
  });

  final String busName;
  final String pickupPointName;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF6EE),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFB9DEC5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.directions_bus_outlined, color: Color(0xFF146236)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$busName • $pickupPointName',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationComposer extends StatelessWidget {
  const _ConversationComposer({
    required this.controller,
    required this.isWritable,
    required this.isSending,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool isWritable;
  final bool isSending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: isWritable
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        enabled: !isSending,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 1000,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Message',
                          hintText: 'Type a message about this request',
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: isSending ? null : onSend,
                      icon: isSending
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send),
                    ),
                  ],
                )
              : const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lock_outline, color: Color(0xFF59675E)),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This conversation is closed and is now read-only.',
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final WaitConversationMessage message;

  @override
  Widget build(BuildContext context) {
    final mine = message.isMine;
    return Semantics(
      label:
          '${mine ? 'Your message' : 'Message from ${message.senderName}'}, ${message.sentAtLabel}',
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: mine ? const Color(0xFF146236) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: mine ? null : Border.all(color: const Color(0xFFD7E4DA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mine)
                Text(
                  message.senderName,
                  style: const TextStyle(
                    color: Color(0xFF146236),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              Text(
                message.message,
                style: TextStyle(color: mine ? Colors.white : null),
              ),
              const SizedBox(height: 4),
              Text(
                message.sentAtLabel,
                style: TextStyle(
                  color: mine ? const Color(0xFFD9F0E0) : Colors.grey.shade600,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConversationState extends StatelessWidget {
  const _ConversationState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 36),
        Icon(icon, size: 44, color: const Color(0xFF59675E)),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(message, textAlign: TextAlign.center),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 16),
          Center(
            child: OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ),
        ],
      ],
    );
  }
}

class WaitConversationMessage {
  const WaitConversationMessage({
    required this.id,
    required this.senderName,
    required this.message,
    required this.sentAtLabel,
    required this.isMine,
  });

  final int id;
  final String senderName;
  final String message;
  final String sentAtLabel;
  final bool isMine;

  factory WaitConversationMessage.fromJson(Map<String, dynamic> json) {
    return WaitConversationMessage(
      id: _conversationInt(json['id']),
      senderName: _conversationString(json['sender_name'], 'Driver'),
      message: _conversationString(json['message']),
      sentAtLabel: _conversationDateTime(json['sent_at']),
      isMine: json['is_mine'] == true,
    );
  }
}

class WaitConversationException implements Exception {
  const WaitConversationException(this.message);

  final String message;
}

Map<String, dynamic> _conversationMap(Object? value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

List<T> _conversationList<T>(
  Object? value,
  T Function(Map<String, dynamic>) mapper,
) {
  if (value is! List) {
    return <T>[];
  }
  return value
      .whereType<Map<String, dynamic>>()
      .map(mapper)
      .toList(growable: false);
}

String _conversationString(Object? value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

int _conversationInt(Object? value) {
  return value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;
}

String _conversationDateTime(Object? value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) {
    return 'Time unavailable';
  }

  final local = parsed.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute $suffix';
}
