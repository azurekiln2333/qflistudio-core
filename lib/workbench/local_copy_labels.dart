// 项目在这台设备上的状态，写成首页用的一句短话。电脑的「这台电脑」一列和
// 手机项目行的第二行用同一份说法。

import 'local_copy.dart';

/// 本机仓库没有远端：别的设备上没有这一份，也没有地方可推。
bool localCopyOnlyHere(LocalCopyStatus status) =>
    status.phase == LocalCopyPhase.complete &&
    status.isRepository &&
    status.origin == null;

/// 状态的短话，以及它要不要人留意（落后、没推送、只在这台设备、没下完）。
(String, bool) localCopyLabel(LocalCopyStatus status) {
  final behind = status.behind;
  if (behind != null && behind > 0) return ('落后 $behind 个提交', true);
  if (localCopyOnlyHere(status)) return ('只在这台设备', true);
  final unpushed = status.unpushed;
  if (unpushed != null && unpushed > 0) return ('$unpushed 个提交没推送', true);
  return switch (status.phase) {
    LocalCopyPhase.notDownloaded => ('没下载', false),
    LocalCopyPhase.downloading => (
      switch (status.progress) {
        final progress? => '下载中 ${(progress * 100).round()}%',
        null => '下载中',
      },
      false,
    ),
    LocalCopyPhase.partial => ('只有近期历史', false),
    LocalCopyPhase.complete => ('已下载', false),
    LocalCopyPhase.failed => ('没下完', true),
  };
}
