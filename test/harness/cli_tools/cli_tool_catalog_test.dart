@Timeout(Duration(seconds: 20))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';

void main() {
  test('catalog has exactly 14 entries in PRD order', () {
    expect(kCliToolCatalog, hasLength(14));
    expect(
      <CliToolId>[for (final spec in kCliToolCatalog) spec.id],
      <CliToolId>[
        CliToolId.herdr,
        CliToolId.codex,
        CliToolId.claude,
        CliToolId.pi,
        CliToolId.gemini,
        CliToolId.opencode,
        CliToolId.agy,
        CliToolId.qwen,
        CliToolId.kimi,
        CliToolId.cursorAgent,
        CliToolId.copilot,
        CliToolId.git,
        CliToolId.gh,
        CliToolId.node,
      ],
    );
  });

  test('catalog ids are unique and stable strings', () {
    final ids = <String>{for (final spec in kCliToolCatalog) spec.id.id};
    expect(ids, hasLength(kCliToolCatalog.length));
    expect(CliToolId.cursorAgent.id, 'cursor-agent');
    expect(CliToolId.fromId('cursor-agent'), CliToolId.cursorAgent);
    expect(CliToolId.fromId('CUDA'), isNull);
  });

  test('every entry has a label, executable name and fixed version args', () {
    for (final spec in kCliToolCatalog) {
      expect(spec.label.trim(), isNotEmpty, reason: spec.id.id);
      expect(spec.executableNames, isNotEmpty, reason: spec.id.id);
      expect(spec.executableNames.first.trim(), isNotEmpty, reason: spec.id.id);
      expect(spec.versionArguments, isNotEmpty, reason: spec.id.id);
      // 版本参数不接受用户文本：目录只保存固定字面量。
      for (final argument in spec.versionArguments) {
        expect(argument, isNotEmpty, reason: spec.id.id);
      }
    }
  });

  test('lookup by id and ordered id list match the catalog', () {
    for (final spec in kCliToolCatalog) {
      expect(cliToolSpecFor(spec.id), same(spec));
    }
    expect(kCliToolOrder, <CliToolId>[
      for (final spec in kCliToolCatalog) spec.id,
    ]);
  });
}
