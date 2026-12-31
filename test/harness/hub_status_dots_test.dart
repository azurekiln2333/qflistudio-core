@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/ui/hub_status.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

/// 状态圆点：不随主题变、彼此可分辨、未知画空心圈。
void main() {
  test('六种状态的颜色互不相同', () {
    final colors = <Color>{};
    for (final status in HarnessSessionStatus.values) {
      final color = harnessStatusDotColor(status);
      if (color != null) colors.add(color);
    }
    expect(colors.length, 5, reason: '五个实心色加一个空心圈，实心色不能重复');
  });

  test('在跑、等你、没过取自颜色表，空闲和做完保持原色', () {
    const light = QfliTokens.light();
    const dark = QfliTokens.dark();
    expect(light.wait, dark.wait);
    expect(light.error, dark.error);
    expect(
      harnessStatusDotColor(HarnessSessionStatus.blocked),
      light.wait,
    );
    expect(
      harnessStatusDotColor(HarnessSessionStatus.working),
      light.running,
    );
    expect(
      harnessStatusDotColor(HarnessSessionStatus.idle),
      const Color(0xFF9CA3AF),
    );
    expect(
      harnessStatusDotColor(HarnessSessionStatus.done),
      const Color(0xFF3B82F6),
    );
    expect(
      harnessStatusDotColor(HarnessSessionStatus.exited),
      light.error,
    );
  });

  test('未知状态没有实心色', () {
    expect(harnessStatusDotColor(HarnessSessionStatus.unknown), isNull);
  });

  test('未知状态的描边用固定语义灰', () {
    // 裁定 R3：圆点颜色不跟主题变，未知状态也不能回落主题前景色，
    // 否则深浅主题下同一状态颜色不同（见下一条用例）。
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF123456));
    expect(
      harnessStatusDotBorderColor(scheme, HarnessSessionStatus.unknown),
      const Color(0xFF6B7280),
    );
  });

  test('实心状态的描边与填充同色', () {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF123456));
    for (final status in HarnessSessionStatus.values) {
      final fill = harnessStatusDotColor(status);
      if (fill == null) continue;
      expect(harnessStatusDotBorderColor(scheme, status), fill);
    }
  });

  test('状态字：等你用等你的字色，做完用普通字色', () {
    for (final (theme, tokens) in [
      (AppTheme.light, const QfliTokens.light()),
      (AppTheme.dark, const QfliTokens.dark()),
    ]) {
      Color of(HarnessSessionStatus status) =>
          harnessStatusColor(theme.colorScheme, status);
      expect(of(HarnessSessionStatus.blocked), tokens.waitText);
      expect(of(HarnessSessionStatus.working), tokens.runningText);
      expect(of(HarnessSessionStatus.exited), tokens.errorText);
      expect(of(HarnessSessionStatus.done), tokens.ink);
    }
  });

  test('颜色不随主题变', () {
    final light = ColorScheme.fromSeed(seedColor: const Color(0xFF123456));
    final dark = ColorScheme.fromSeed(
      seedColor: const Color(0xFF123456),
      brightness: Brightness.dark,
    );
    for (final status in HarnessSessionStatus.values) {
      expect(
        harnessStatusDotBorderColor(light, status),
        harnessStatusDotBorderColor(dark, status),
        reason: '${status.name} 的描边在深浅主题下相同',
      );
    }
  });
}
