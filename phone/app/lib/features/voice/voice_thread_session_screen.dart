import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import '../composer/attachment_picker.dart';
import '../composer/composer.dart';
import '../composer/pending_send.dart';
import '../thread/attachment_opener.dart';
import '../thread/thread_screen.dart';
import 'speech_engine.dart';
import 'voice_conversation_controller.dart';

class VoiceThreadSessionScreen extends StatefulWidget {
  const VoiceThreadSessionScreen({
    super.key,
    required this.apiClient,
    required this.profile,
    this.profileName,
    this.onProfileNameResolved,
    this.threadId,
    this.initialTitle,
    this.attachmentOpener = const PlatformAttachmentOpener(),
    this.speechInput,
    this.speechOutput,
    this.filePicker,
    this.initialAttachments = const <BlobMetadata>[],
    this.autoStartVoiceConversation = false,
  });

  final BridgeApiClient apiClient;
  final String profile;
  final String? profileName;
  final void Function(String name)? onProfileNameResolved;
  final String? threadId;
  final String? initialTitle;
  final AttachmentOpener attachmentOpener;
  final SpeechInput? speechInput;
  final SpeechOutput? speechOutput;
  final ComposerFilePicker? filePicker;
  final List<BlobMetadata> initialAttachments;
  final bool autoStartVoiceConversation;

  @override
  State<VoiceThreadSessionScreen> createState() =>
      _VoiceThreadSessionScreenState();
}

class _VoiceThreadSessionScreenState extends State<VoiceThreadSessionScreen> {
  final GlobalKey<ThreadScreenState> _threadKey =
      GlobalKey<ThreadScreenState>();

  late final SpeechInput _speechInput;
  late final SpeechOutput _speechOutput;
  late final VoiceConversationController _voiceController;
  final ValueNotifier<bool> _composerSending = ValueNotifier<bool>(false);
  String? _manualSpeakingMessageId;
  List<ChatMessage> _latestMessages = const <ChatMessage>[];

  @override
  void initState() {
    super.initState();
    _speechInput = widget.speechInput ?? PlatformSpeechInput();
    _speechOutput = widget.speechOutput ?? PlatformSpeechOutput();
    _voiceController = VoiceConversationController(
      speechInput: _speechInput,
      speechOutput: _speechOutput,
      sendVoiceMessage: _sendVoiceMessage,
    );

    if (widget.autoStartVoiceConversation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_toggleVoiceConversation());
      });
    }
  }

  @override
  void dispose() {
    _voiceController.dispose();
    _composerSending.dispose();
    super.dispose();
  }

  String? get _activeThreadId =>
      _threadKey.currentState?.activeThreadId ?? widget.threadId;

  PendingSend _sendVoiceMessage({
    required String text,
    required String? threadId,
    required String idempotencyKey,
  }) {
    final pending = PendingSend.toThread(
      apiClient: widget.apiClient,
      profile: widget.profile,
      thread: threadId ?? _activeThreadId,
      text: text,
      source: 'voice',
      idempotencyKey: idempotencyKey,
    );
    unawaited(
      pending.result.then<void>(
        (sent) => _threadKey.currentState?.reloadThreadForSent(sent.threadId),
        onError: (Object _) {
          // The voice controller awaits the same result and reports failures.
        },
      ),
    );
    return pending;
  }

  Future<void> _toggleVoiceConversation() async {
    if (_manualSpeakingMessageId != null) {
      await _speechOutput.stop();
      if (!mounted) return;
      setState(() {
        _manualSpeakingMessageId = null;
      });
    }
    if (_voiceController.isActive) {
      await _voiceController.endConversation();
      return;
    }
    final settings = widget.apiClient.settingsStore.load();
    await _voiceController.start(
      threadId: _activeThreadId,
      localeId: settings.speechLocale,
      autoSend: settings.autoSendOnSpeechPause,
      readRepliesAloud: settings.readRepliesAloud,
      existingMessages: _latestMessages,
    );
  }

  Future<void> _handleManualSpeak(ChatMessage message) async {
    if (_voiceController.isActive) {
      await _voiceController.endConversation();
    }
    if (_manualSpeakingMessageId == message.id) {
      await _speechOutput.stop();
      if (mounted) {
        setState(() {
          _manualSpeakingMessageId = null;
        });
      }
      return;
    }
    final locale = widget.apiClient.settingsStore.load().speechLocale;
    setState(() {
      _manualSpeakingMessageId = message.id;
    });
    await _speechOutput.speak(
      text: message.plainText,
      localeId: locale,
      onComplete: () {
        if (mounted && _manualSpeakingMessageId == message.id) {
          setState(() {
            _manualSpeakingMessageId = null;
          });
        }
      },
      onError: (errorMessage) {
        if (!mounted) return;
        if (_manualSpeakingMessageId == message.id) {
          setState(() {
            _manualSpeakingMessageId = null;
          });
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errorMessage)),
        );
      },
    );
  }

  void _handleMessagesChanged(List<ChatMessage> messages) {
    _latestMessages = messages;
    unawaited(_voiceController.onMessagesUpdated(messages));
  }

  @override
  Widget build(BuildContext context) {
    return ComposerScope(
      apiClient: widget.apiClient,
      child: ThreadScreen(
        key: _threadKey,
        apiClient: widget.apiClient,
        profile: widget.profile,
        profileName: widget.profileName,
        onProfileNameResolved: widget.onProfileNameResolved,
        threadId: widget.threadId,
        initialTitle: widget.initialTitle,
        attachmentOpener: widget.attachmentOpener,
        onSpeakMessage: _handleManualSpeak,
        speakingMessageId: _manualSpeakingMessageId,
        onMessagesChanged: _handleMessagesChanged,
        headerActions: [
          ListenableBuilder(
            listenable: Listenable.merge([_voiceController, _composerSending]),
            builder: (context, _) {
              final active = _voiceController.isActive;
              final colors = context.dockColors;
              return Padding(
                padding: const EdgeInsets.only(left: 4, right: 4),
                child: IconButton(
                  key: const Key('thread_header_voice_button'),
                  tooltip: active ? 'In conversation' : 'Conversation',
                  constraints: const BoxConstraints(
                    minWidth: DockMetrics.minTouchTarget,
                    minHeight: DockMetrics.minTouchTarget,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: !active && _composerSending.value
                      ? null
                      : _toggleVoiceConversation,
                  color: active ? colors.accent : colors.secondaryLabel,
                  icon: Icon(
                    active
                        ? CupertinoIcons.waveform_circle_fill
                        : CupertinoIcons.headphones,
                    size: 22,
                  ),
                ),
              );
            },
          ),
        ],
        composerBuilder: ({
          required String profile,
          String? thread,
          required void Function(String threadId) onSent,
        }) {
          return Composer(
            profile: profile,
            thread: thread,
            onSent: onSent,
            apiClient: widget.apiClient,
            filePicker: widget.filePicker,
            speechInput: _speechInput,
            voiceController: _voiceController,
            onToggleVoiceConversation: _toggleVoiceConversation,
            onSendingChanged: (sending) => _composerSending.value = sending,
            initialAttachments: widget.initialAttachments,
          );
        },
      ),
    );
  }
}
