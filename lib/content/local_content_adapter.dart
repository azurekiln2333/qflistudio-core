import 'package:flutter/foundation.dart';

import '../models/tutorial.dart';
import '../services/studio_profile.dart';
import 'content_repository.dart';

/// Converts the aggregate content contract into the legacy page models.
///
/// The pages still expose lesson and example detail routes, while the source
/// of truth is now the typed aggregate repository. Product filtering belongs
/// here so every offline page applies the same language/type rules.
abstract final class LocalContentAdapter {
  static Future<Tutorial?> loadTutorial({
    required ContentRepository repository,
    required String language,
    required String displayName,
    String? productKey,
  }) async {
    final entries = await repository.tutorials(
      filter: _filter(language: language, productKey: productKey),
    );
    if (entries.isEmpty) return null;

    // Lessons without fixtures still resolve them from the paired example. The
    // lookup runs before the background build so the isolate receives plain
    // content models only.
    final examples =
        entries.any(
          (entry) =>
              entry.lessons.any((lesson) => lesson.inputFixtures.isEmpty),
        )
        ? await repository.examples(
            filter: _filter(language: language, productKey: productKey),
          )
        : const <ExampleContent>[];
    final input = _TutorialBuildInput(
      entries: entries,
      examples: examples,
      displayName: displayName,
      runtime: _runtime(),
    );
    if (_useBackgroundModelBuild(entries: entries, examples: examples)) {
      return compute(
        _tutorialFromContent,
        input,
        debugLabel: 'build-tutorial-model',
      );
    }
    return _tutorialFromContent(input);
  }

  static Future<List<ExampleCode>> loadExamples({
    required ContentRepository repository,
    required String language,
    String? productKey,
  }) async {
    final entries = await repository.examples(
      filter: _filter(language: language, productKey: productKey),
    );
    if (_useBackgroundModelBuild(
      entries: const <TutorialContent>[],
      examples: entries,
    )) {
      return compute(
        _exampleCodesFromContent,
        entries,
        debugLabel: 'build-example-models',
      );
    }
    return _exampleCodesFromContent(entries);
  }

  static ContentFilter _filter({required String language, String? productKey}) {
    final key = productKey?.trim().toLowerCase();
    final lang = language.trim().toLowerCase();
    if (key != null && key != StudioProductCatalog.qfliStudioKey) {
      return ContentFilter.forProduct(key);
    }
    // 主 App 自己没有课程：它的目录是各语言产品发布内容的合集。
    // 只有调用方拿不出来内容语言时才不过滤。`language` 等于产品 id
    // 就是这种情况；否则（如 java 页面传 'java'）照常按语言过滤。
    if (key == StudioProductCatalog.qfliStudioKey && lang == key) {
      return const ContentFilter();
    }
    return ContentFilter(language: language);
  }

  static TutorialRuntime _runtime() {
    final profile = StudioProfile.current;
    return TutorialRuntime(
      kind: profile?.runtimeKind ?? 'offline-content',
      status: profile?.runtimeStatus ?? 'unavailable',
      engine: profile?.runtimeKind ?? 'offline content',
    );
  }
}

class _TutorialBuildInput {
  const _TutorialBuildInput({
    required this.entries,
    required this.examples,
    required this.displayName,
    required this.runtime,
  });

  final List<TutorialContent> entries;
  final List<ExampleContent> examples;
  final String displayName;
  final TutorialRuntime runtime;
}

/// Rough size gate for the background model build. Small widget-test fixtures
/// stay synchronous (pumpAndSettle-friendly); the shipped multi-megabyte
/// catalog crosses this gate and is converted off the UI isolate.
bool _useBackgroundModelBuild({
  required List<TutorialContent> entries,
  required List<ExampleContent> examples,
}) {
  var work = examples.length * 2;
  for (final entry in entries) {
    work += 2;
    for (final lesson in entry.lessons) {
      work +=
          2 +
          ((lesson.explain.length +
                  lesson.code.length +
                  lesson.output.length) >>
              12);
    }
  }
  for (final example in examples) {
    work += (example.code.length + example.expectedOutput.length) >> 12;
  }
  return work > 512;
}

Tutorial _tutorialFromContent(_TutorialBuildInput input) {
  final pairedFixtures = <String, Map<String, String>>{};
  for (final example in input.examples) {
    final lessonId = example.sourceLessonId;
    if (lessonId != null && example.inputFixtures.isNotEmpty) {
      pairedFixtures.putIfAbsent(lessonId, () => example.inputFixtures);
    }
  }
  final first = input.entries.first;
  return Tutorial(
    language: first.language,
    type: first.type,
    displayName: input.displayName,
    schemaVersion: 1,
    updatedAt: first.updatedAt,
    runtime: input.runtime,
    chapters: [
      for (final entry in input.entries)
        TutorialChapter(
          id: entry.id,
          title: entry.title,
          lessons: [
            for (final lesson in entry.lessons)
              TutorialLesson(
                id: lesson.id,
                type: entry.type,
                language: entry.language,
                level: entry.level,
                inputFixtures: lesson.inputFixtures.isNotEmpty
                    ? lesson.inputFixtures
                    : pairedFixtures[lesson.id] ?? const {},
                title: lesson.title,
                summary: lesson.summary,
                concepts: lesson.concepts,
                explain: lesson.explain,
                code: lesson.code,
                output: lesson.output,
                objective: lesson.objective,
                prerequisites: lesson.prerequisites,
                pitfalls: lesson.pitfalls,
                tasks: [
                  for (final exercise in lesson.exercises)
                    TutorialTask(
                      prompt: exercise.prompt,
                      hint: exercise.hint,
                      answer: exercise.answer,
                    ),
                ],
              ),
          ],
        ),
    ],
    examples: const [],
  );
}

List<ExampleCode> _exampleCodesFromContent(List<ExampleContent> entries) => [
  for (final entry in entries)
    ExampleCode(
      id: entry.id,
      type: entry.type,
      language: entry.language,
      level: entry.level,
      title: entry.title,
      summary: entry.summary,
      code: entry.code,
      output: entry.expectedOutput,
      sourceLessonId: entry.sourceLessonId,
      concepts: entry.concepts,
      inputFixtures: entry.inputFixtures,
    ),
];
