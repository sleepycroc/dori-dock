// allow: SIZE_OK — cohesive Composer widget owning text input, attachment upload chips, dictation review, and hands-free voice conversation trigger
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';
import '../voice/speech_engine.dart';
import '../voice/voice_conversation_banner.dart';
import '../voice/voice_conversation_controller.dart';
import 'attachment_picker.dart';
import 'composer_draft.dart';

class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.profile,
    this.thread,
    required this.onSent,
    this.apiClient,
    this.filePicker,
    this.speechInput,
    this.voiceController,
    this.onToggleVoiceConversation,
    this.onSendingChanged,
    this.initialAttachments = const <BlobMetadata>[],
  });

  final String profile;
  final String? thread;
  final void Function(String threadId) onSent;
  final BridgeApiClient? apiClient;
  final ComposerFilePicker? filePicker;
  final SpeechInput? speechInput;
  final VoiceConversationController? voiceController;
  final VoidCallback? onToggleVoiceConversation;
  final ValueChanged<bool>? onSendingChanged;
  final List<BlobMetadata> initialAttachments;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final LayerLink _capsuleLink = LayerLink();
  late ComposerDraftController _draft;
  String? _savedTextThread;
  late ComposerFilePicker _filePicker;
  late SpeechInput _speechInput;

  bool _dictating = false;
  bool _focused = false;
  String _dictationPreview = '';

  BridgeApiClient get _resolvedClient {
    final direct = widget.apiClient;
    if (direct != null) return direct;
    final inherited = ComposerScope.maybeOf(context);
    if (inherited != null) return inherited.apiClient;
    throw StateError('Composer requires an apiClient or ComposerScope');
  }

  @override
  void initState() {
    super.initState();
    _filePicker = widget.filePicker ?? PlatformComposerFilePicker();
    _speechInput = widget.speechInput ?? PlatformSpeechInput();
    _focusNode.addListener(_handleFocusChange);
    widget.voiceController?.addListener(_handleVoiceChange);
  }

  void _handleFocusChange() {
    if (!mounted) return;
    setState(() {
      _focused = _focusNode.hasFocus;
    });
  }

  void _handleVoiceChange() {
    setState(() {
      // The conversation takes over the microphone from dictation.
      if (widget.voiceController!.isActive) {
        _dictating = false;
        _dictationPreview = '';
      }
    });
  }

  ComposerDraftController _createDraft() => ComposerDraftController(
    apiClient: _resolvedClient,
    profile: widget.profile,
    thread: widget.thread,
    onSendStateChanged: () {
      if (mounted) setState(() {});
    },
  );

  bool _draftInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_draftInitialized) {
      _draft = _createDraft();
      for (final blob in widget.initialAttachments) {
        _draft.addUploadedBlob(blob);
      }
      _restoreSavedText();
      _draftInitialized = true;
    }
  }

  /// Puts back the text left unsent in this conversation, even after a restart.
  void _restoreSavedText() {
    _savedTextThread = _draft.thread;
    final saved = _draft.apiClient.settingsStore.loadDraft(
      _draft.profile,
      _savedTextThread,
    );
    if (saved.isEmpty) return;
    _textController.text = saved;
    _draft.updateTextFromKeyboard(saved);
  }

  void _saveText() {
    _savedTextThread = _draft.thread;
    unawaited(
      _draft.apiClient.settingsStore.saveDraft(
        _draft.profile,
        _savedTextThread,
        _draft.text,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voiceController != widget.voiceController) {
      oldWidget.voiceController?.removeListener(_handleVoiceChange);
      widget.voiceController?.addListener(_handleVoiceChange);
    }
    if (oldWidget.profile != widget.profile) {
      _draft.cancelSend();
      _draft = _createDraft();
      _textController.clear();
      _restoreSavedText();
    } else if (oldWidget.thread != widget.thread && widget.thread != null) {
      _draft.thread = widget.thread;
      // Voice can create the thread while the typed message is still pending.
      final previous = _savedTextThread;
      if (previous == null && _draft.text.isNotEmpty) {
        _saveText();
        unawaited(
          _draft.apiClient.settingsStore.saveDraft(_draft.profile, previous, ''),
        );
      }
    }
  }

  @override
  void dispose() {
    widget.voiceController?.removeListener(_handleVoiceChange);
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    _draft.cancelSend();
    if (_dictating) {
      unawaited(_speechInput.cancelListening());
    }
    _textController.dispose();
    super.dispose();
  }

  Future<void> _openAttachmentSheet() async {
    if (_draft.sending || _draft.uploading || _dictating) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('composer_pick_photo_option'),
                leading: const Icon(CupertinoIcons.photo),
                title: const Text('Photo'),
                onTap: () => Navigator.of(sheetContext).pop('photo'),
              ),
              ListTile(
                key: const Key('composer_pick_file_option'),
                leading: const Icon(CupertinoIcons.folder),
                title: const Text('File'),
                onTap: () => Navigator.of(sheetContext).pop('file'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    if (choice == 'photo') {
      await _pickAndUpload(_filePicker.pickPhotos);
    } else if (choice == 'file') {
      await _pickAndUpload(_filePicker.pickFiles);
    }
  }

  Future<void> _pickAndUpload(
    Future<List<PickedLocalFile>> Function() pickFn,
  ) async {
    List<PickedLocalFile> files;
    try {
      files = await pickFn();
    } on Object {
      if (!mounted) return;
      setState(() {
        _draft.setError('Could not load the file.');
      });
      return;
    }
    if (files.isEmpty || !mounted) return;

    setState(() {
      _draft.setUploading(true);
      _draft.setError(null);
    });

    try {
      final client = _resolvedClient;
      for (final file in files) {
        final uploaded = await client.uploadBlob(
          bytes: file.bytes,
          filename: file.name,
          mimeType: file.mimeType,
        );
        if (!mounted) return;
        setState(() {
          _draft.addUploadedBlob(uploaded);
        });
      }
    } on BridgeApiException catch (e) {
      if (mounted) {
        setState(() {
          _draft.setError(e.message);
        });
      }
    } on BridgeNetworkException catch (e) {
      if (mounted) {
        setState(() {
          _draft.setError(e.message);
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _draft.setError('File upload failed.');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _draft.setUploading(false);
        });
      }
    }
  }

  Future<void> _toggleDictation() async {
    if (_draft.sending || _draft.uploading) return;
    if (widget.voiceController?.isActive == true) {
      await widget.voiceController!.endConversation();
    }

    if (_dictating) {
      await _speechInput.stopListening();
      if (!mounted) return;
      setState(() {
        if (_dictationPreview.trim().isNotEmpty) {
          _draft.setDictatedText(_dictationPreview);
          _textController.text = _draft.text;
          _textController.selection = TextSelection.collapsed(
            offset: _textController.text.length,
          );
          _saveText();
        }
        _dictating = false;
        _dictationPreview = '';
      });
      return;
    }

    final locale = _resolvedClient.settingsStore.load().speechLocale;
    setState(() {
      _dictating = true;
      _dictationPreview = '';
      _draft.setError(null);
    });

    final ok = await _speechInput.startListening(
      localeId: locale,
      onResult: (update) {
        if (!mounted || !_dictating) return;
        setState(() {
          _dictationPreview = update.text;
          if (update.isFinal) {
            _dictating = false;
            _dictationPreview = '';
            _draft.setDictatedText(update.text);
            _textController.text = _draft.text;
            _textController.selection = TextSelection.collapsed(
              offset: _textController.text.length,
            );
            _saveText();
          }
        });
      },
      onEndedWithoutSpeech: () {
        if (!mounted) return;
        setState(() {
          _dictating = false;
          _dictationPreview = '';
        });
      },
      onError: (errorMessage) {
        if (!mounted) return;
        setState(() {
          _dictating = false;
          _dictationPreview = '';
          _draft.setError(errorMessage);
        });
      },
    );
    if (!ok && mounted) {
      setState(() {
        _dictating = false;
      });
    }
  }

  Future<void> _handleDiscard() async {
    if (_draft.sending || _draft.uploading) return;
    if (_dictating) {
      await _speechInput.cancelListening();
    }
    if (!mounted) return;
    setState(() {
      _dictating = false;
      _dictationPreview = '';
      _draft.discard();
      _textController.clear();
    });
    _saveText();
  }

  // Until a new conversation has its thread, only one of typing and voice may
  // send, otherwise each would create a thread of its own.
  bool get _canSend =>
      _draft.canSubmit &&
      !_dictating &&
      !(_draft.thread == null && widget.voiceController?.isActive == true);

  bool get _canDiscard =>
      !_draft.sending &&
      !_draft.uploading &&
      (_dictating || _draft.text.isNotEmpty);

  Future<void> _handleSend() async {
    if (!_canSend) return;
    final draft = _draft;
    final sentFrom = _savedTextThread;
    final submission = draft.submit();
    setState(() {});
    widget.onSendingChanged?.call(true);
    try {
      final res = await submission;
      unawaited(
        draft.apiClient.settingsStore.saveDraft(draft.profile, sentFrom, ''),
      );
      if (!mounted || draft != _draft) return;
      _savedTextThread = draft.thread;
      _textController.clear();
      setState(() {});
      widget.onSent(res.threadId);
    } on Object {
      if (mounted) {
        setState(() {});
      }
    } finally {
      if (mounted) widget.onSendingChanged?.call(false);
    }
  }

  List<(String, DraftAttachment)> _numberedAttachments() {
    var img = 0;
    var vid = 0;
    var fil = 0;
    final list = <(String, DraftAttachment)>[];
    for (final attachment in _draft.attachments) {
      final blob = attachment.blob;
      final kind = ChatAttachmentKind.classify(
        mime: blob.mime,
        name: blob.name,
      );
      final n = switch (kind) {
        ChatAttachmentKind.image => ++img,
        ChatAttachmentKind.video => ++vid,
        ChatAttachmentKind.file => ++fil,
      };
      list.add((kind.tokenForIndex(n), attachment));
    }
    return list;
  }

  Future<void> _openActionsMenu() async {
    final action = await Navigator.of(context).push(
      _ActionsMenuRoute(
        capsuleLink: _capsuleLink,
        barrierLabel: MaterialLocalizations.of(context)
            .modalBarrierDismissLabel,
        itemsBuilder: _buildMenuItems,
      ),
    );
    if (!mounted) return;
    action?.call();
  }

  // Each item closes the menu with its action, which runs once the menu is
  // gone so a sheet it opens is not stacked under the menu.
  List<Widget> _buildMenuItems(BuildContext menuContext) {
    final voiceCtrl = widget.voiceController;
    final busy = _draft.sending || _draft.uploading;
    final voiceActive = voiceCtrl?.isActive ?? false;
    VoidCallback? choose(VoidCallback? action) =>
        action == null ? null : () => Navigator.of(menuContext).pop(action);
    return [
      MenuItemButton(
        key: const Key('composer_attach_button'),
        leadingIcon: const Icon(CupertinoIcons.paperclip, size: 18),
        onPressed: choose(busy || _dictating ? null : _openAttachmentSheet),
        child: const Text('Attach file'),
      ),
      MenuItemButton(
        key: const Key('composer_mic_button'),
        leadingIcon: const Icon(CupertinoIcons.mic, size: 18),
        onPressed: choose(busy ? null : _toggleDictation),
        child: const Text('Dictate'),
      ),
      if (voiceCtrl != null)
        MenuItemButton(
          key: const Key('composer_voice_mode_button'),
          leadingIcon: Icon(
            voiceActive
                ? CupertinoIcons.waveform_circle_fill
                : CupertinoIcons.headphones,
            size: 18,
          ),
          onPressed: choose(
            _draft.sending ? null : widget.onToggleVoiceConversation,
          ),
          child: Text(voiceActive ? 'End voice chat' : 'Voice mode'),
        ),
    ];
  }

  Widget _buildMoreButton(DockColors colors) {
    return IconButton(
      key: const Key('composer_more_button'),
      tooltip: 'More actions',
      constraints: const BoxConstraints(
        minWidth: DockMetrics.minTouchTarget,
        minHeight: DockMetrics.minTouchTarget,
      ),
      padding: EdgeInsets.zero,
      onPressed: _draft.sending ? null : _openActionsMenu,
      icon: Icon(
        CupertinoIcons.plus_circle,
        size: 22,
        color: _draft.sending ? colors.tertiaryLabel : colors.secondaryLabel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;
    final voiceCtrl = widget.voiceController;
    final attachments = _numberedAttachments();
    final canSend = _canSend;
    // While typing, the leading actions fold into one menu so the text gets
    // the width; dictation keeps them so stopping stays one tap away.
    final collapseLeading =
        (_focused || _textController.text.isNotEmpty) && !_dictating;
    final borderColor = _focused
        ? colors.composerFocusedBorder
        : colors.composerUnfocusedBorder;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (voiceCtrl != null) VoiceConversationBanner(controller: voiceCtrl),
        Container(
          decoration: BoxDecoration(
            color: colors.background,
            border: Border(
              top: BorderSide(color: colors.separator, width: 0.5),
            ),
          ),
          padding: DockMetrics.composerOuterPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_draft.waitingForConnection)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.wifi_slash,
                        size: 14,
                        color: colors.waiting,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Pending',
                          key: const Key('composer_waiting_text'),
                          style: type.caption.copyWith(
                            color: colors.waiting,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('composer_retry_button'),
                        onPressed: _draft.retryNow,
                        child: const Text('Resend'),
                      ),
                    ],
                  ),
                ),
              if (_draft.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.exclamationmark_triangle,
                        size: 14,
                        color: colors.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _draft.errorMessage!,
                          key: const Key('composer_error_text'),
                          style: type.caption.copyWith(color: colors.error),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_dictating)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.waveform,
                        size: 14,
                        color: colors.secondaryLabel,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _dictationPreview.trim().isEmpty
                              ? 'Listening…'
                              : _dictationPreview,
                          key: const Key('composer_dictation_preview'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: type.caption.copyWith(
                            color: colors.secondaryLabel,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (_draft.source == 'voice' &&
                  _draft.text.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
                  child: Text(
                    'Review the transcript and tap Send.',
                    key: const Key('composer_voice_review_hint'),
                    style: type.caption.copyWith(color: colors.secondaryLabel),
                  ),
                ),
              if (attachments.isNotEmpty || _draft.uploading)
                Padding(
                  padding: const EdgeInsets.only(left: 2, right: 2, bottom: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (token, attachment) in attachments)
                        InputChip(
                          key: Key('composer_attachment_chip_${attachment.id}'),
                          label: Text(
                            '$token ${attachment.blob.name}',
                            style: type.caption.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.underline,
                              decorationColor: colors.accent,
                            ),
                          ),
                          onDeleted: _draft.sending
                              ? null
                              : () {
                                  setState(() {
                                    _draft.removeAttachment(attachment.id);
                                  });
                                },
                          deleteButtonTooltipMessage: 'Remove attachment',
                        ),
                      if (_draft.uploading)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                    ],
                  ),
                ),
              // The actions menu follows the capsule's top edge so it always
              // opens above the capsule, clear of the typed lines.
              CompositedTransformTarget(
                link: _capsuleLink,
                child: DecoratedBox(
                  key: const Key('composer_capsule'),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(
                      DockMetrics.composerRadius,
                    ),
                    border: Border.all(color: borderColor),
                  ),
                  child: Padding(
                    padding: DockMetrics.composerFieldPadding,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (collapseLeading)
                          _buildMoreButton(colors)
                        else ...[
                          IconButton(
                            key: const Key('composer_attach_button'),
                            tooltip: 'Attach file',
                            constraints: const BoxConstraints(
                              minWidth: DockMetrics.minTouchTarget,
                              minHeight: DockMetrics.minTouchTarget,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed:
                                (_draft.sending ||
                                    _draft.uploading ||
                                    _dictating)
                                ? null
                                : _openAttachmentSheet,
                            icon: Icon(
                              CupertinoIcons.paperclip,
                              size: 19,
                              color:
                                  (_draft.sending ||
                                      _draft.uploading ||
                                      _dictating)
                                  ? colors.tertiaryLabel
                                  : colors.secondaryLabel,
                            ),
                          ),
                          IconButton(
                            key: const Key('composer_mic_button'),
                            tooltip: _dictating ? 'Stop dictation' : 'Dictate',
                            constraints: const BoxConstraints(
                              minWidth: DockMetrics.minTouchTarget,
                              minHeight: DockMetrics.minTouchTarget,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: (_draft.sending || _draft.uploading)
                                ? null
                                : _toggleDictation,
                            icon: Icon(
                              _dictating
                                  ? CupertinoIcons.stop_circle_fill
                                  : CupertinoIcons.mic,
                              size: 19,
                              color: _dictating
                                  ? colors.error
                                  : (_draft.sending || _draft.uploading)
                                  ? colors.tertiaryLabel
                                  : colors.secondaryLabel,
                            ),
                          ),
                          if (voiceCtrl != null)
                            ListenableBuilder(
                              listenable: voiceCtrl,
                              builder: (context, _) {
                                final active = voiceCtrl.isActive;
                                return IconButton(
                                  key: const Key('composer_voice_mode_button'),
                                  tooltip: active
                                      ? 'End voice chat'
                                      : 'Voice mode',
                                  constraints: const BoxConstraints(
                                    minWidth: DockMetrics.minTouchTarget,
                                    minHeight: DockMetrics.minTouchTarget,
                                  ),
                                  padding: EdgeInsets.zero,
                                  onPressed: _draft.sending
                                      ? null
                                      : widget.onToggleVoiceConversation,
                                  icon: Icon(
                                    active
                                        ? CupertinoIcons.waveform_circle_fill
                                        : CupertinoIcons.headphones,
                                    size: 19,
                                    color: active
                                        ? colors.accent
                                        : _draft.sending
                                        ? colors.tertiaryLabel
                                        : colors.secondaryLabel,
                                  ),
                                );
                              },
                            ),
                        ],
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: TextField(
                              key: const Key('composer_text_field'),
                              controller: _textController,
                              focusNode: _focusNode,
                              enabled: !_draft.sending && !_dictating,
                              minLines: DockMetrics.composerMinLines,
                              maxLines: DockMetrics.composerMaxLines,
                              textInputAction: TextInputAction.newline,
                              style: type.body.copyWith(color: colors.label),
                              onChanged: (val) {
                                setState(() {
                                  _draft.updateTextFromKeyboard(val);
                                });
                                _saveText();
                              },
                              decoration: InputDecoration(
                                hintText:
                                    (_draft.thread ?? widget.thread) == null
                                    ? 'New message…'
                                    : 'Reply…',
                                hintStyle: type.body.copyWith(
                                  color: colors.tertiaryLabel,
                                ),
                                isDense: true,
                                filled: false,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 10,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                              ),
                            ),
                          ),
                        ),
                        if (_canDiscard)
                          IconButton(
                            key: const Key('composer_discard_button'),
                            tooltip: 'Discard',
                            constraints: const BoxConstraints(
                              minWidth: DockMetrics.minTouchTarget,
                              minHeight: DockMetrics.minTouchTarget,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: _handleDiscard,
                            icon: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 18,
                              color: colors.secondaryLabel,
                            ),
                          ),
                        IconButton(
                          key: const Key('composer_send_button'),
                          tooltip: 'Send',
                          constraints: const BoxConstraints(
                            minWidth: DockMetrics.minTouchTarget,
                            minHeight: DockMetrics.minTouchTarget,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: canSend ? _handleSend : null,
                          icon: _draft.sending
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.secondaryLabel,
                                  ),
                                )
                              : Icon(
                                  CupertinoIcons.arrow_up_circle_fill,
                                  size: 26,
                                  color: canSend
                                      ? colors.accent
                                      : colors.secondaryLabel.withValues(
                                          alpha: 0.45,
                                        ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The composer's actions menu: its bottom edge sits a small gap above the
/// capsule and follows it, so the menu never covers the text being typed.
/// It leaves focus in the text field so the keyboard stays up.
class _ActionsMenuRoute extends PopupRoute<VoidCallback> {
  _ActionsMenuRoute({
    required this.capsuleLink,
    required this.barrierLabel,
    required this.itemsBuilder,
  }) : super(requestFocus: false);

  static const double _gap = 6;

  final LayerLink capsuleLink;
  final List<Widget> Function(BuildContext menuContext) itemsBuilder;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final menuTheme = Theme.of(context).popupMenuTheme;
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: capsuleLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: const Offset(0, -_gap),
        child: Material(
          color: menuTheme.color,
          surfaceTintColor: menuTheme.surfaceTintColor,
          elevation: menuTheme.elevation ?? 4,
          shape: menuTheme.shape,
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: itemsBuilder(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    );
  }
}

class ComposerScope extends InheritedWidget {
  const ComposerScope({
    super.key,
    required this.apiClient,
    required super.child,
  });

  final BridgeApiClient apiClient;

  static ComposerScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ComposerScope>();
  }

  @override
  bool updateShouldNotify(ComposerScope oldWidget) =>
      !identical(oldWidget.apiClient, apiClient);
}
