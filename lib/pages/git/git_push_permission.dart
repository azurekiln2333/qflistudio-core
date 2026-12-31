import 'package:flutter/foundation.dart';

import '../../git/git_backend.dart';

/// Category of push failure caused by missing permissions or branch protection.
enum GitPushBlockKind {
  /// Token or account lacks repository write permission (`repo` / contents:write).
  missingRepoWritePermission,

  /// Token lacks `workflow` permission when pushing `.github/workflows` changes.
  missingWorkflowPermission,

  /// Target branch is protected by repository rulesets or branch protection.
  branchProtected,

  /// Remote requires authentication or the current authorization expired.
  authenticationRequired,
}

/// Structured diagnosis for a push failure that requires user authorization or
/// permission adjustment rather than silent retry.
@immutable
class GitPushPermissionIssue {
  const GitPushPermissionIssue({
    required this.kind,
    required this.title,
    required this.missingPermission,
    required this.detail,
  });

  final GitPushBlockKind kind;

  /// Short heading describing why the push stopped.
  final String title;

  /// Exact missing permission or protection rule shown to the user.
  final String missingPermission;

  /// Original or summarized failure detail.
  final String detail;
}

/// Classifies a Git push error when it is caused by missing permissions,
/// expired credentials, or repository branch protection.
///
/// Returns `null` for non-permission errors (such as network timeouts or
/// non-fast-forward rejections).
GitPushPermissionIssue? diagnoseGitPushPermissionIssue(
  String error, {
  String? errorKind,
}) {
  final trimmed = error.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();

  // 1. Workflow scope missing (GitHub refuses `.github/workflows` without `workflow`).
  if (lower.contains('workflow') &&
      (lower.contains('scope') ||
          lower.contains('refusing to allow') ||
          lower.contains('permission') ||
          lower.contains('without `workflow`') ||
          lower.contains('403'))) {
    return GitPushPermissionIssue(
      kind: GitPushBlockKind.missingWorkflowPermission,
      title: '推送已停止：缺少工作流权限',
      missingPermission: '缺少 workflow 权限，无法推送 .github/workflows 改动',
      detail: trimmed,
    );
  }

  // 2. Protected branch / repository ruleset rejection.
  if (lower.contains('protected branch') ||
      lower.contains('branch protection') ||
      lower.contains('gh006') ||
      lower.contains('gh013') ||
      lower.contains('repository rule violations') ||
      lower.contains('required status check') ||
      lower.contains('cannot force push') ||
      lower.contains('受保护') ||
      lower.contains('分支保护')) {
    return GitPushPermissionIssue(
      kind: GitPushBlockKind.branchProtected,
      title: '推送已停止：分支受保护',
      missingPermission: '缺少受保护分支的直接推送权限（需要仓库权限或通过合并请求合入）',
      detail: trimmed,
    );
  }

  // 3. Explicit write / push permission denied (HTTP 403 / permission denied).
  if (lower.contains('403') ||
      lower.contains('permission to ') ||
      lower.contains('permission denied') ||
      lower.contains('write access') ||
      lower.contains('not granted') ||
      lower.contains('forbidden') ||
      lower.contains('缺少权限') ||
      lower.contains('无权') ||
      lower.contains('没有写入权限')) {
    return GitPushPermissionIssue(
      kind: GitPushBlockKind.missingRepoWritePermission,
      title: '推送已停止：缺少仓库写入权限',
      missingPermission: '缺少仓库写入权限（repo / contents:write）',
      detail: trimmed,
    );
  }

  // 4. Generic authentication failure / expired token (401 / authKind).
  if (errorKind == GitOperationException.authKind ||
      lower.contains('401') ||
      lower.contains('authentication failed') ||
      lower.contains('could not read username') ||
      lower.contains('invalid username or token') ||
      lower.contains('bad credentials') ||
      lower.contains('认证失败') ||
      lower.contains('登录已过期')) {
    return GitPushPermissionIssue(
      kind: GitPushBlockKind.authenticationRequired,
      title: '推送已停止：需要重新授权',
      missingPermission: '缺少有效的 GitHub / 仓库访问授权',
      detail: trimmed,
    );
  }

  return null;
}
