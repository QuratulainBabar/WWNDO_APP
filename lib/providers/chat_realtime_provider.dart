import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models/chat_message.dart';
import '../data/services/socket_chat_service.dart';

/// Coordinates open chat threads for sender / traveler / receiver.
///
/// Primary path: Socket.io `chat_message` + `message_receipts`.
/// Backup: FCM → [requestResync] / [requestInboxRefresh], plus a slow poll
/// while a thread is open (covers missed sockets).
class ChatRealtimeProvider extends ChangeNotifier with WidgetsBindingObserver {
  bool _demoMode = false;
  bool _observingLifecycle = false;

  SocketChatService? _socket;
  Future<String?> Function()? _getAccessToken;
  String? _userId;

  StreamSubscription<ChatMessage>? _messageSub;
  StreamSubscription<ChatMessageReceipt>? _receiptSub;
  StreamSubscription<void>? _connectedSub;

  final _messageController = StreamController<ChatMessage>.broadcast();
  final _receiptController = StreamController<ChatMessageReceipt>.broadcast();
  final _resyncController = StreamController<String?>.broadcast();
  final _inboxRefreshController = StreamController<void>.broadcast();

  /// Latest known receipt status by message id (lowercase). Survives races
  /// where a receipt arrives before the optimistic send is confirmed.
  final Map<String, ChatReceiptStatus> _receiptByMessageId = {};

  /// Conversation ids that currently have an open chat screen mounted.
  final _openConversations = <String>{};

  Timer? _openPollTimer;

  /// Invoked when a peer message arrives for a conversation that is not open,
  /// so the chat tab badge can refresh live.
  void Function()? onIncomingPeerMessage;

  Stream<ChatMessage> get onMessage => _messageController.stream;
  Stream<ChatMessageReceipt> get onReceipt => _receiptController.stream;

  /// Emits the conversation id that should refresh, or `null` to refresh all
  /// open conversations (e.g. after app resume / FCM).
  Stream<String?> get onResyncNeeded => _resyncController.stream;

  /// Fires when the Chats inbox list should re-fetch conversation previews.
  Stream<void> get onInboxRefreshNeeded => _inboxRefreshController.stream;

  bool get isConnected => _socket?.isConnected ?? false;

  bool isConversationOpen(String conversationId) =>
      _openConversations.contains(conversationId.toLowerCase());

  /// Highest receipt status seen for [messageId], if any.
  ChatReceiptStatus? receiptStatusFor(String? messageId) {
    if (messageId == null || messageId.isEmpty) return null;
    return _receiptByMessageId[messageId.toLowerCase()];
  }

  Future<void> start({
    required Future<String?> Function() getAccessToken,
    String? userId,
    bool demoMode = false,
  }) async {
    _ensureLifecycleObserver();
    _getAccessToken = getAccessToken;
    _userId = userId;
    _demoMode = demoMode;

    if (demoMode) {
      await stop();
      _demoMode = true;
      notifyListeners();
      return;
    }

    _socket ??= SocketChatService(getAccessToken: () async {
      final getter = _getAccessToken;
      if (getter == null) return null;
      return getter();
    });
    _socket!.setUserId(userId);
    _wireSocketStreams();
    await _socket!.connect();
    _ensureOpenPoll();
    notifyListeners();
  }

  void _wireSocketStreams() {
    final socket = _socket;
    if (socket == null) return;
    _messageSub?.cancel();
    _receiptSub?.cancel();
    _connectedSub?.cancel();

    _messageSub = socket.onMessage.listen((message) {
      if (_messageController.isClosed) return;
      _messageController.add(message);
      final cid = message.conversationId;
      if (cid == null || cid.isEmpty) return;
      if (!isConversationOpen(cid)) {
        requestInboxRefresh();
      }
    });

    _receiptSub = socket.onReceipt.listen((receipt) {
      for (final id in receipt.messageIds) {
        if (id.isEmpty) continue;
        final key = id.toLowerCase();
        final prev = _receiptByMessageId[key];
        _receiptByMessageId[key] = prev == null
            ? receipt.status
            : maxChatReceiptStatus(prev, receipt.status);
      }
      if (!_receiptController.isClosed) {
        _receiptController.add(receipt);
      }
      notifyListeners();
    });

    _connectedSub = socket.onConnected.listen((_) {
      notifyListeners();
      if (_openConversations.isNotEmpty) {
        // Catch anything missed while reconnecting.
        requestResync();
      }
    });
  }

  Future<void> ensureConnected() async {
    if (_demoMode) return;
    final socket = _socket;
    if (socket == null) return;
    socket.setUserId(_userId);
    await socket.connect();
  }

  void joinConversation(String conversationId) {
    if (conversationId.isEmpty) return;
    _openConversations.add(conversationId.toLowerCase());
    _socket?.joinConversation(conversationId);
    unawaited(ensureConnected());
    _ensureOpenPoll();
  }

  void ackRead(String conversationId) {
    if (conversationId.isEmpty) return;
    _socket?.ackRead(conversationId);
  }

  void leaveConversation(String conversationId) {
    _openConversations.remove(conversationId.toLowerCase());
    _socket?.leaveConversation(conversationId);
    if (_openConversations.isEmpty) {
      _stopOpenPoll();
    }
  }

  /// Ask any open chat screen matching [conversationId] (or all if null) to
  /// re-fetch messages from REST and merge them into the live thread.
  void requestResync([String? conversationId]) {
    if (_resyncController.isClosed || _openConversations.isEmpty) return;
    if (conversationId != null &&
        conversationId.isNotEmpty &&
        !isConversationOpen(conversationId)) {
      _resyncController.add(null);
      return;
    }
    _resyncController.add(conversationId);
  }

  /// Ask any mounted Chats inbox to reload conversation previews from REST.
  void requestInboxRefresh() {
    if (_inboxRefreshController.isClosed) return;
    _inboxRefreshController.add(null);
    onIncomingPeerMessage?.call();
  }

  Future<void> stop() async {
    _stopOpenPoll();
    _messageSub?.cancel();
    _receiptSub?.cancel();
    _connectedSub?.cancel();
    _messageSub = null;
    _receiptSub = null;
    _connectedSub = null;
    _socket?.dispose();
    _socket = null;
    _openConversations.clear();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_onAppResumed());
    }
  }

  Future<void> _onAppResumed() async {
    await ensureConnected();
    if (_openConversations.isNotEmpty) {
      requestResync();
    }
  }

  void _ensureLifecycleObserver() {
    if (_observingLifecycle) return;
    WidgetsBinding.instance.addObserver(this);
    _observingLifecycle = true;
  }

  void _ensureOpenPoll() {
    if (_demoMode || _openConversations.isEmpty) {
      _stopOpenPoll();
      return;
    }
    if (_openPollTimer != null) return;
    // Slow backup only — sockets are the primary path.
    _openPollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_openConversations.isEmpty) {
        _stopOpenPoll();
        return;
      }
      requestResync();
    });
  }

  void _stopOpenPoll() {
    _openPollTimer?.cancel();
    _openPollTimer = null;
  }

  @override
  void dispose() {
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    unawaited(stop());
    _messageController.close();
    _receiptController.close();
    _resyncController.close();
    _inboxRefreshController.close();
    _receiptByMessageId.clear();
    super.dispose();
  }
}
