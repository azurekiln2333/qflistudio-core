import 'dart:io';

import 'package:path/path.dart' as p;

import '../editor/project_history.dart';
import '../services/runner_service.dart';

/// 「代码」页签的首个真实文件解析。
///
/// 项目还没有打开的标签页时，按优先级挑出要打开的那一个：
/// 1. 最近打开记录（ProjectHistory）中仍存在的文件：先激活标签，再按标签
///    顺序取第一个仍然存在的。
/// 2. 项目根的 README.md / README.zh-CN.md / readme.md。
/// 3. 项目入口（[RunnerService.findEntry]：`.qfli/project.json` 的
///    entryFile，其次各语言入口名）。
/// 4. 根目录下首个可读源码文件：入口名（main/index/app）优先，其余按文件
///    名排序取第一个；隐藏文件和会话记忆 history.json 不算。
///
/// 都找不到时返回 null：调用方照常打开编辑器，由它呈现自己的空会话，
/// 中间主区不出现空白占位页。
Future<String?> resolveProjectEntryFile(String projectPath) async {
  final root = p.normalize(p.absolute(projectPath));
  final session = await ProjectHistory.load(root);
  final recent = <String>[
    if (session.activeFile case final active?) active,
    ...session.openFiles,
  ];
  for (final rel in recent) {
    if (rel.isEmpty || p.isAbsolute(rel)) continue;
    final abs = p.normalize(p.join(root, rel));
    if (!p.isWithin(root, abs)) continue;
    if (await File(abs).exists()) return abs;
  }
  for (final name in const ['README.md', 'README.zh-CN.md', 'readme.md']) {
    final abs = p.join(root, name);
    if (await File(abs).exists()) return abs;
  }
  final entry = RunnerService.findEntry(root);
  if (entry != null) return p.normalize(p.absolute(entry));
  return _firstRootSourceFile(root);
}

Future<String?> _firstRootSourceFile(String root) async {
  final directory = Directory(root);
  if (!await directory.exists()) return null;
  final files = <String>[];
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = p.basename(entity.path);
    if (name.startsWith('.') || name == 'history.json') continue;
    if (_sourceExtensions.contains(p.extension(name).toLowerCase())) {
      files.add(name);
    }
  }
  if (files.isEmpty) return null;
  files.sort();
  for (final name in files) {
    final stem = p.basenameWithoutExtension(name).toLowerCase();
    if (stem == 'main' || stem == 'index' || stem == 'app') {
      return p.join(root, name);
    }
  }
  return p.join(root, files.first);
}

/// 根目录兜底扫描认的源码/配置扩展名。README 已在前面单独处理，这里不含
///  Markdown；锁文件、构建产物不在列表里。
const Set<String> _sourceExtensions = {
  '.c',
  '.cc',
  '.cpp',
  '.cs',
  '.css',
  '.dart',
  '.go',
  '.h',
  '.hpp',
  '.htm',
  '.html',
  '.java',
  '.js',
  '.json',
  '.jsx',
  '.kt',
  '.kts',
  '.lua',
  '.m',
  '.mm',
  '.php',
  '.ps1',
  '.py',
  '.rb',
  '.rs',
  '.scss',
  '.sh',
  '.sql',
  '.svelte',
  '.swift',
  '.toml',
  '.ts',
  '.tsx',
  '.vue',
  '.xml',
  '.yaml',
  '.yml',
};
