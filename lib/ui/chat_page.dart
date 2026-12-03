import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../xiaozhi/xiaozhi_client.dart';
import 'call_page.dart';
import 'settings_page.dart';
import 'widgets.dart';

/// The main chat screen: a clean, modern assistant chat in the style
/// of the ChatGPT / Gemini mobile apps.
///
/// * App bar with the assistant avatar, name and live status.
/// * Rounded message bubbles: user on the right, assistant on the left.
/// * A rounded text composer with a send button.
/// * A prominent hold-to-talk mic button with pulsing rings and a live
///   waveform while listening or speaking.
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.client});

  final XiaozhiClient client;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _activationDialogShown = false;
  int _lastMessageCount = 0;

  XiaozhiClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    _client.addListener(_onClientChanged);
    _lastMessageCount = _client.messages.length;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void dispose() {
    _client.removeListener(_onClientChanged);
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onClientChanged() {
    final code = _client.activationCode;
    if (code != null && !_activationDialogShown) {
      _activationDialogShown = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showActivationDialog(code),
      );
    }
    if (_client.messages.length != _lastMessageCount) {
      _lastMessageCount = _client.messages.length;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToBottom(),
      );
    }
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _showActivationDialog(String code) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        return AlertDialog(
          title: const Text('Activate this device'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _client.activationMessage ??
                    'Enter this code in the console to pair the device:',
              ),
              const SizedBox(height: 16),
              Center(
                child: SelectableText(
                  code,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    letterSpacing: 8,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                Navigator.of(context).pop();
              },
              child: const Text('Copy code'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ],
        );
      },
    );
    _client.clearActivationCode();
  }

  void _sendText() {
    final text = _textController.text;
    if (text.trim().isEmpty) return;
    _textController.clear();
    _client.sendText(text);
  }

  String get _hintText {
    if (_client.isListening) return 'Listening… release to send';
    if (_client.isSpeaking) return 'Speaking… tap the mic to interrupt';
    return 'Hold the mic to talk';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _client,
      builder: (context, child) {
        final colorScheme = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const AssistantAvatar(size: 40),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Xiaozhi',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      _client.statusText,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.call),
                tooltip: 'Live call',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CallPage(client: _client),
                    ),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: 'Settings',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SettingsPage(client: _client),
                    ),
                  );
                },
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child:
                    _client.messages.isEmpty
                        ? _EmptyState(client: _client)
                        : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          itemCount: _client.messages.length,
                          itemBuilder: (context, index) {
                            return ChatBubble(
                              message: _client.messages[index],
                            );
                          },
                        ),
              ),
              LiveWaveform(
                level:
                    _client.isSpeaking
                        ? _client.speakingLevel
                        : _client.micLevel,
                active: _client.isListening || _client.isSpeaking,
                height: 40,
              ),
              Text(
                _hintText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              MicButton(
                client: _client,
                onHoldStart: () => _client.startListeningManual(),
                onHoldEnd: () => _client.stopListeningManual(),
                onTap: () {
                  if (_client.isSpeaking) _client.abortSpeaking();
                },
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        decoration: InputDecoration(
                          hintText: 'Type a message…',
                          filled: true,
                          fillColor: colorScheme.surfaceContainerHigh,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                        ),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendText(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.camera_alt),
                      tooltip: 'Take a photo',
                      onPressed: () => _client.takePhotoManually(),
                    ),
                    IconButton.filled(
                      icon: const Icon(Icons.send),
                      tooltip: 'Send',
                      onPressed: _sendText,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Shown before the first message: a friendly greeting and a few
/// suggestions, like a fresh ChatGPT / Gemini conversation.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.client});

  final XiaozhiClient client;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AssistantAvatar(size: 72),
            const SizedBox(height: 20),
            Text(
              'Hi, I\'m Xiaozhi',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Talk to me, or tap the phone icon for a live call. '
              'I can also see — ask me what I see and I\'ll take a photo.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _SuggestionChip(
                  label: 'What do you see?',
                  onTap: () => client.sendText('What do you see?'),
                ),
                _SuggestionChip(
                  label: 'Tell me a joke',
                  onTap: () => client.sendText('Tell me a joke'),
                ),
                _SuggestionChip(
                  label: 'What can you do?',
                  onTap: () => client.sendText('What can you do?'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(label: Text(label), onPressed: onTap);
  }
}
