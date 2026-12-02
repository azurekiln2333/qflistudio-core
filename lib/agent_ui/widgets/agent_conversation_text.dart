import 'package:flutter/material.dart';

/// Incremental plain text, shared without importing a chat/provider widget.
///
/// Streaming changes only the final bounded chunk. Settled prefix widgets are
/// reused verbatim, so their paragraphs do not reshape on every live delta.
/// Text replacements and style changes rebuild the cached chunks.
class AgentConversationText extends StatefulWidget {
  const AgentConversationText({
    super.key,
    required this.text,
    this.style,
    this.selectable = true,
    this.keyPrefix = 'agent-text',
  });

  final String text;
  final TextStyle? style;
  final bool selectable;
  final String keyPrefix;

  @override
  State<AgentConversationText> createState() => _AgentConversationTextState();
}

class _AgentConversationTextState extends State<AgentConversationText> {
  static const int _chunkSize = 2048;
  final List<Widget> _settled = <Widget>[];
  String _seen = '';
  String _tail = '';
  int _consumed = 0;

  @override
  void initState() {
    super.initState();
    _consume();
  }

  @override
  void didUpdateWidget(covariant AgentConversationText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.style != widget.style ||
        oldWidget.selectable != widget.selectable ||
        oldWidget.keyPrefix != widget.keyPrefix) {
      _reset();
    }
    if (widget.text != _seen) _consume();
  }

  void _reset() {
    _settled.clear();
    _seen = '';
    _tail = '';
    _consumed = 0;
  }

  void _consume() {
    final text = widget.text;
    if (!text.startsWith(_seen)) _reset();
    var start = _consumed;
    while (text.length - start > _chunkSize) {
      final limit = start + _chunkSize;
      // Search only a bounded suffix, not the entire remaining response.
      var end = limit;
      var endedAtLineBreak = false;
      final searchEnd = (limit + _chunkSize).clamp(0, text.length);
      for (var index = limit - 1; index < searchEnd; index++) {
        if (text.codeUnitAt(index) == 10) {
          end = index + 1;
          endedAtLineBreak = true;
          break;
        }
      }
      // Leave a final chunk mutable until a later append settles it.
      if (end >= text.length) break;
      // A hard boundary must not split a UTF-16 surrogate pair. A newline
      // already separates chunks, so leave the complete next character intact.
      if (!endedAtLineBreak) {
        final unit = text.codeUnitAt(end);
        if (unit >= 0xDC00 && unit <= 0xDFFF) end--;
      }
      // Text widgets already form separate paragraphs. Consume the boundary
      // newline instead of adding an empty trailing line to the settled chunk.
      final newlineLength = endedAtLineBreak &&
              end > start + 1 &&
              text.codeUnitAt(end - 2) == 13
          ? 2
          : endedAtLineBreak
          ? 1
          : 0;
      final chunkEnd = end - newlineLength;
      _settled.add(
        _buildChunk(_settled.length, text.substring(start, chunkEnd)),
      );
      start = end;
    }
    _consumed = start;
    _tail = text.substring(start);
    _seen = text;
  }

  Widget _buildChunk(int index, String text) {
    final key = ValueKey('${widget.keyPrefix}-chunk-$index');
    return RepaintBoundary(
      key: key,
      child: widget.selectable
          ? SelectableText(text, style: widget.style)
          : Text(text, style: widget.style),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_settled.isEmpty) return _buildChunk(0, _tail);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ..._settled,
        if (_tail.isNotEmpty) _buildChunk(_settled.length, _tail),
      ],
    );
  }
}
