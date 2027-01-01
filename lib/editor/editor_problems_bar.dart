import 'package:flutter/material.dart';

import '../services/studio_profile.dart';
import '../theme/qfli_tokens.dart';
import 'editor_analysis_controller.dart';

String _status(EditorAnalysisController analysis) => analysis.pending
    ? '正在检查…'
    : analysis.unavailableReason ??
          (analysis.checked
              ? analysis.problems.isEmpty
                    ? '本地检查未发现问题'
                    : '问题 ${analysis.problems.length}'
              : '尚未检查');

/// Whether this product says anything about local checks at all.
bool editorChecksOffered(EditorAnalysisController analysis) =>
    analysis.analyzer != null ||
    (StudioProfile.current?.productKey ?? StudioProductCatalog.qfliStudioKey) !=
        StudioProductCatalog.qfliStudioKey;

class EditorProblemsBar extends StatelessWidget {
  const EditorProblemsBar({
    super.key,
    required this.analysis,
    required this.onOpenProblems,
    required this.child,
    this.showStatus = true,
  });
  final EditorAnalysisController analysis;
  final VoidCallback onOpenProblems;
  final Widget child;

  /// False where an [EditorProblemsChip] says the same in another bar.
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    if (!editorChecksOffered(analysis)) return child;
    return Column(
      // The code keeps its place in the tree when the status line comes or
      // goes, and with it the scroll position.
      children: [
        Expanded(child: child),
        if (showStatus)
          ListenableBuilder(
            listenable: analysis,
            builder: (context, _) => Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: InkWell(
                key: const ValueKey('editor-problems-status'),
                onTap: onOpenProblems,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.rule, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _status(analysis),
                          style: Theme.of(context).textTheme.labelSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The same entry as [EditorProblemsBar], short enough to share the status
/// line. A file that was not checked never reads as clean.
class EditorProblemsChip extends StatelessWidget {
  const EditorProblemsChip({
    super.key,
    required this.analysis,
    required this.onOpenProblems,
  });
  final EditorAnalysisController analysis;
  final VoidCallback onOpenProblems;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: analysis,
      builder: (context, _) {
        final count = analysis.problems.length;
        final color = count > 0 ? scheme.error : scheme.onSurfaceVariant;
        return Tooltip(
          message: _status(analysis),
          child: InkWell(
            key: const ValueKey('editor-problems-status'),
            borderRadius: QfliTokens.radiusAll,
            onTap: onOpenProblems,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.rule, size: 15, color: color),
                  const SizedBox(width: 4),
                  Text(
                    analysis.pending
                        ? '检查中'
                        : analysis.unavailableReason != null ||
                              !analysis.checked
                        ? '未检查'
                        : '问题 $count',
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Actual bounded editor panel. Availability failures never appear as clean code.
class EditorProblemsPanel extends StatelessWidget {
  const EditorProblemsPanel({
    super.key,
    required this.analysis,
    required this.onClose,
  });
  final EditorAnalysisController analysis;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: ListenableBuilder(
      listenable: analysis,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxHeight < 56) {
            return InkWell(
              onTap: onClose,
              child: Center(
                child: Text(
                  '问题 · ${_status(analysis)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          }
          return Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '问题',
                      style: Theme.of(context).textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '重新检查',
                    onPressed: () => analysis.requestAnalysis(immediate: true),
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    key: const ValueKey('close-editor-problems'),
                    tooltip: '关闭问题面板',
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (analysis.pending) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: analysis.problems.isEmpty
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.all(12),
                        child: SelectableText(_status(analysis)),
                      )
                    : ListView.builder(
                        key: const ValueKey('editor-problems-list'),
                        itemCount: analysis.problems.length,
                        itemBuilder: (context, index) {
                          final problem = analysis.problems[index];
                          return ListTile(
                            leading: Icon(switch (problem.severity) {
                              CodeDiagnosticSeverity.error =>
                                Icons.error_outline,
                              CodeDiagnosticSeverity.warning =>
                                Icons.warning_amber,
                              _ => Icons.info_outline,
                            }),
                            title: Text(problem.message),
                            subtitle: Text(
                              '${analysis.location(problem)}'
                              '${problem.source.isEmpty ? '' : ' · ${problem.source}'}'
                              '${problem.code.isEmpty ? '' : ' ${problem.code}'}',
                            ),
                            onTap: () => analysis.navigate(problem),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
