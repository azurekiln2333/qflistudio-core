import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../content/asset_content_repository.dart';
import '../content/content_repository.dart';
import '../content/local_content_adapter.dart';
import '../editor/editor_fonts.dart';
import '../i18n/studio_localizations.dart';
import '../models/tutorial.dart';
import '../services/studio_profile.dart';
import '../shell/large_screen_controller.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../services/example_code_store.dart';
import '../widgets/code_snippet.dart';
import '../widgets/collapsed_search_field.dart';
import '../widgets/language_badge.dart';
import '../widgets/page_styles.dart';
import '../widgets/workbench_tokens.dart';
import '../theme/qfli_tokens.dart';

/// 离线语言 App 的第二页：从随包 JSON 加载入门教程。
class LocalTutorialsTab extends StatefulWidget {
  const LocalTutorialsTab({
    super.key,
    required this.language,
    this.repository,
    this.store,
    this.auth,
    this.settings,
  });

  final String language;
  final ContentRepository? repository;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;

  @override
  State<LocalTutorialsTab> createState() => _LocalTutorialsTabState();
}

class _LocalTutorialsTabState extends State<LocalTutorialsTab> {
  late ContentRepository _repository;
  late Future<Tutorial?> _tutorial;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? AssetContentRepository();
    _tutorial = _loadTutorial();
  }

  @override
  void didUpdateWidget(covariant LocalTutorialsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language ||
        oldWidget.repository != widget.repository) {
      _repository = widget.repository ?? AssetContentRepository();
      _tutorial = _loadTutorial();
    }
  }

  Future<Tutorial?> _loadTutorial() => LocalContentAdapter.loadTutorial(
    repository: _repository,
    language: widget.language,
    displayName: _displayName(widget.language),
    productKey: StudioProfile.current?.productKey,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    final content = FutureBuilder<Tutorial?>(
      future: _tutorial,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final tutorial = snapshot.data;
        if (tutorial == null) {
          return _LocalContentError(message: l10n.localTutorialMissing);
        }
        return _TutorialList(
          tutorial: tutorial,
          store: widget.store,
          auth: widget.auth,
          settings: widget.settings,
        );
      },
    );
    return Scaffold(
      appBar: largeScreen
          ? null
          : AppBar(
              centerTitle: false,
              title: Text(
                l10n.tutorial,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
      body: _largeScreenPageBody(context, l10n.tutorial, content),
    );
  }
}

/// 教程与示例代码的合并页（R6）。
///
/// 顶栏标题是「教程」。一条语言栏由教程和示例代码共用。两段内容在同一页内切换。
/// 语言和搜索词在切换后保留。难度回到「全部」，因为难度选项按当前栏目计算。
/// 每段各自加载。一段慢不阻塞另一段。
class TutorialCenterPage extends StatefulWidget {
  const TutorialCenterPage({
    super.key,
    required this.language,
    this.repository,
    this.store,
    this.auth,
    this.settings,
    this.examples,
    this.initialSection = TutorialCenterSection.tutorial,
  });

  final String language;
  final ContentRepository? repository;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;
  final ExampleCodeStore? examples;
  final TutorialCenterSection initialSection;

  /// 教程段的栏目标签键。
  static const tutorialSectionKey = ValueKey('tutorial-center-tutorial');

  /// 示例代码段的栏目标签键。
  static const examplesSectionKey = ValueKey('tutorial-center-examples');

  @override
  State<TutorialCenterPage> createState() => _TutorialCenterPageState();
}

/// 合并页的两个栏目。
enum TutorialCenterSection { tutorial, examples }

class _TutorialCenterPageState extends State<TutorialCenterPage>
    with SingleTickerProviderStateMixin {
  late ContentRepository _repository;
  late TabController _sections;
  late Future<Tutorial?> _tutorial;
  Future<_ExampleCatalog>? _examples;

  /// 示例段是否已挂载。首次选中才挂载；挂载后与教程段一起保活，来回切换
  /// 不重建列表状态，也不重复全量过滤。
  bool _examplesMounted = false;

  /// 教程和示例代码共用的一份筛选状态（语言、难度、搜索词）。
  final _filter = _ContentFilterSelection();

  /// 搜索栏是否展开。折叠时顶栏只显示一个搜索图标（R6，与主页同一套控件）。
  bool _searchOpen = false;

  @override
  void initState() {
    super.initState();
    _sections = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialSection.index,
    );
    _repository = widget.repository ?? AssetContentRepository();
    _tutorial = _loadTutorial();
    _examplesMounted = widget.initialSection == TutorialCenterSection.examples;
    if (_examplesMounted) {
      _examples = _loadExamples();
    }
  }

  @override
  void didUpdateWidget(covariant TutorialCenterPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language ||
        oldWidget.repository != widget.repository ||
        oldWidget.examples != widget.examples) {
      _repository = widget.repository ?? AssetContentRepository();
      _tutorial = _loadTutorial();
      if (_sections.index == TutorialCenterSection.examples.index) {
        _examplesMounted = true;
        _examples = _loadExamples();
      } else {
        _examplesMounted = false;
        _examples = null;
      }
    }
  }

  @override
  void dispose() {
    _sections.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<Tutorial?> _loadTutorial() => LocalContentAdapter.loadTutorial(
    repository: _repository,
    language: widget.language,
    displayName: _displayName(widget.language),
    productKey: StudioProfile.current?.productKey,
  );

  Future<_ExampleCatalog> _loadExamples() async {
    final catalog = await _loadExampleCatalog(
      repository: _repository,
      language: widget.language,
      store: widget.examples,
    );
    if (catalog.savedUnavailable && mounted) _reportSavedExamplesUnavailable();
    return catalog;
  }

  void _selectSection(int index) {
    setState(() {
      _sections.index = index;
      // 难度选项按栏目计算：保留上一栏目的难度会把新栏目筛成空列表。
      _filter.level = null;
      if (index == TutorialCenterSection.examples.index) {
        _examplesMounted = true;
        _examples ??= _loadExamples();
      }
    });
  }

  void _openSearch() {
    setState(() {
      _searchOpen = true;
      _filter.query.clear();
    });
  }

  /// 折叠搜索栏会清空搜索词，和主页一致。
  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _filter.query.clear();
    });
  }

  void _reportSavedExamplesUnavailable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showSavedExamplesUnavailable(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    final l10n = StudioLocalizations.of(context);
    final labels = _ContentLabels(context);
    final sections = Expanded(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _keepSection(
            visible: _sections.index == TutorialCenterSection.tutorial.index,
            child: _buildTutorialSection(),
          ),
          if (_examplesMounted)
            _keepSection(
              visible: _sections.index == TutorialCenterSection.examples.index,
              child: _buildExamplesSection(),
            ),
        ],
      ),
    );
    final content = Column(
      children: [
        TabBar(
          key: const ValueKey('tutorial-center-sections'),
          controller: _sections,
          onTap: _selectSection,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          labelPadding: const EdgeInsets.symmetric(horizontal: 12),
          tabs: [
            Tab(
              key: TutorialCenterPage.tutorialSectionKey,
              height: 36,
              child: Center(child: Text(l10n.tutorial)),
            ),
            Tab(
              key: TutorialCenterPage.examplesSectionKey,
              height: 36,
              child: Center(child: Text(l10n.examples)),
            ),
          ],
        ),
        sections,
      ],
    );
    final searchControl = _searchOpen
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 320,
                child: CollapsedSearchField(
                  fieldKey: const ValueKey('content-query'),
                  controller: _filter.query,
                  label: l10n.searchContent,
                  clearTooltip: labels.clear,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(
                tooltip: l10n.exitSearch,
                onPressed: _closeSearch,
                icon: const Icon(Icons.close),
              ),
            ],
          )
        : CollapsedSearchButton(
            tooltip: l10n.searchContent,
            onPressed: _openSearch,
          );
    return Scaffold(
      appBar: largeScreen
          ? null
          : AppBar(
              toolbarHeight: _searchOpen
                  ? collapsedSearchToolbarHeight(context)
                  : null,
              leading: _searchOpen
                  ? IconButton(
                      tooltip: l10n.exitSearch,
                      icon: const Icon(Icons.arrow_back),
                      onPressed: _closeSearch,
                    )
                  : null,
              automaticallyImplyLeading: false,
              centerTitle: false,
              title: _searchOpen
                  ? CollapsedSearchField(
                      fieldKey: const ValueKey('content-query'),
                      controller: _filter.query,
                      label: l10n.searchContent,
                      clearTooltip: labels.clear,
                      onChanged: (_) => setState(() {}),
                    )
                  : Text(
                      l10n.tutorial,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
              actions: _searchOpen
                  ? const [SizedBox(width: 8)]
                  : [
                      CollapsedSearchButton(
                        tooltip: l10n.searchContent,
                        onPressed: _openSearch,
                      ),
                      const SizedBox(width: 8),
                    ],
            ),
      body: largeScreen
          ? Column(
              children: [
                _LargeScreenTutorialHeader(
                  title: l10n.tutorial,
                  tutorialLabel: l10n.tutorial,
                  examplesLabel: l10n.examples,
                  selectedIndex: _sections.index,
                  onSelectSection: _selectSection,
                  searchControl: searchControl,
                ),
                sections,
              ],
            )
          : content,
    );
  }

  Widget _buildTutorialSection() => FutureBuilder<Tutorial?>(
    future: _tutorial,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final tutorial = snapshot.data;
      if (tutorial == null) {
        return _LocalContentError(
          message: StudioLocalizations.of(context).localTutorialMissing,
        );
      }
      return _TutorialList(
        tutorial: tutorial,
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
        selection: _filter,
        searchInToolbar: true,
      );
    },
  );

  /// 选中的 section 显示，未选中的保活但不可见、不可聚焦、不可点。
  Widget _keepSection({required bool visible, required Widget child}) =>
      Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: visible,
          child: ExcludeFocus(
            excluding: !visible,
            child: ExcludeSemantics(
              excluding: !visible,
              child: IgnorePointer(ignoring: !visible, child: child),
            ),
          ),
        ),
      );

  Widget _buildExamplesSection() {
    final future = _examples ??= _loadExamples();
    return FutureBuilder<_ExampleCatalog>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final catalog = snapshot.data;
        if (catalog == null || catalog.items.isEmpty) {
          return _LocalContentError(
            message: StudioLocalizations.of(context).localExamplesMissing,
          );
        }
        return _ExampleCodeList(
          items: catalog.items,
          store: widget.store,
          auth: widget.auth,
          settings: widget.settings,
          examples: widget.examples,
          selection: _filter,
          searchInToolbar: true,
        );
      },
    );
  }
}

/// 离线语言 App 的第三页：展示教程 JSON 中的可复制示例代码。
class ExampleCodeTab extends StatefulWidget {
  const ExampleCodeTab({
    super.key,
    required this.language,
    this.repository,
    this.store,
    this.auth,
    this.settings,
    this.examples,
  });

  final String language;
  final ContentRepository? repository;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;
  final ExampleCodeStore? examples;

  @override
  State<ExampleCodeTab> createState() => _ExampleCodeTabState();
}

class _ExampleCodeTabState extends State<ExampleCodeTab> {
  late ContentRepository _repository;
  late Future<List<ExampleCode>> _examples;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? AssetContentRepository();
    _examples = _loadExamples();
  }

  @override
  void didUpdateWidget(covariant ExampleCodeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language ||
        oldWidget.repository != widget.repository ||
        oldWidget.examples != widget.examples) {
      _repository = widget.repository ?? AssetContentRepository();
      _examples = _loadExamples();
    }
  }

  Future<List<ExampleCode>> _loadExamples() async {
    final catalog = await _loadExampleCatalog(
      repository: _repository,
      language: widget.language,
      store: widget.examples,
    );
    if (catalog.savedUnavailable && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showSavedExamplesUnavailable(context);
      });
    }
    return catalog.items;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    final content = FutureBuilder<List<ExampleCode>>(
      future: _examples,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final examples = snapshot.data;
        if (examples == null || examples.isEmpty) {
          return _LocalContentError(message: l10n.localExamplesMissing);
        }
        return _ExampleCodeList(
          items: examples,
          store: widget.store,
          auth: widget.auth,
          settings: widget.settings,
          examples: widget.examples,
        );
      },
    );
    return Scaffold(
      appBar: largeScreen
          ? null
          : AppBar(
              centerTitle: false,
              title: Text(
                l10n.examples,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
      body: _largeScreenPageBody(context, l10n.examples, content),
    );
  }
}

class _TutorialList extends StatefulWidget {
  const _TutorialList({
    required this.tutorial,
    this.store,
    this.auth,
    this.settings,
    this.selection,
    this.searchInToolbar = false,
  });

  final Tutorial tutorial;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;

  /// 合并页传入的共用筛选状态。为 null 时该页自己持有，即旧页面的行为。
  ///
  /// 共用状态归调用方所有。本组件不得 dispose 它。
  final _ContentFilterSelection? selection;

  /// 搜索框已在顶栏的折叠搜索里。筛选栏不再放第二个输入框。
  final bool searchInToolbar;

  @override
  State<_TutorialList> createState() => _TutorialListState();
}

class _TutorialListState extends State<_TutorialList> {
  late final _ContentFilterSelection _ownFilter = _ContentFilterSelection();

  _ContentFilterSelection get _filter => widget.selection ?? _ownFilter;

  Tutorial? _presentationTutorial;
  _ContentFilterSelection? _presentationFilter;
  String _presentationQuery = '';
  String? _presentationLanguage;
  String? _presentationLevel;
  _TutorialPresentation? _presentation;

  @override
  void dispose() {
    _ownFilter.dispose();
    super.dispose();
  }

  _TutorialPresentation _resolvePresentation() {
    final filter = _filter;
    final query = filter.query.text;
    final cached = _presentation;
    if (cached != null &&
        identical(widget.tutorial, _presentationTutorial) &&
        identical(filter, _presentationFilter) &&
        _presentationQuery == query &&
        _presentationLanguage == filter.language &&
        _presentationLevel == filter.level) {
      return cached;
    }
    final lessons = widget.tutorial.allLessons;
    final rows = <({TutorialChapter chapter, TutorialLesson? lesson})>[
      for (final chapter in widget.tutorial.chapters)
        if (chapter.lessons.any((lesson) => _matches(chapter, lesson))) ...[
          (chapter: chapter, lesson: null),
          for (final lesson in chapter.lessons)
            if (_matches(chapter, lesson)) (chapter: chapter, lesson: lesson),
        ],
    ];
    final chapterEntries =
        <({TutorialChapter chapter, List<TutorialLesson> lessons})>[
          for (final chapter in widget.tutorial.chapters)
            if (chapter.lessons.any((lesson) => _matches(chapter, lesson)))
              (
                chapter: chapter,
                lessons: chapter.lessons
                    .where((lesson) => _matches(chapter, lesson))
                    .toList(growable: false),
              ),
        ];
    final resolved = _TutorialPresentation(
      lessons: lessons,
      rows: rows,
      chapterEntries: chapterEntries,
      // 在 memo 里就去重：滤芯栏每次 build 直接取用，不再对全部课时
      // 重复 toSet。
      languages: _dedupeContentLanguages([
        for (final lesson in lessons)
          _contentLanguage(lesson.type, lesson.language),
      ]),
      levels: _dedupeContentLevels([
        for (final lesson in lessons) lesson.level,
      ]),
      count: rows.where((row) => row.lesson != null).length,
    );
    _presentationTutorial = widget.tutorial;
    _presentationFilter = filter;
    _presentationQuery = query;
    _presentationLanguage = filter.language;
    _presentationLevel = filter.level;
    return _presentation = resolved;
  }

  @override
  Widget build(BuildContext context) {
    final presentation = _resolvePresentation();
    final rows = presentation.rows;
    final labels = _ContentLabels(context);
    final count = presentation.count;
    if (LargeScreenScope.maybeOf(context) != null) {
      final chapterEntries = presentation.chapterEntries;
      return _LargeScreenContentList(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
            sliver: SliverToBoxAdapter(
              child: _ContentFilterBar(
                selection: _filter,
                languages: presentation.languages,
                levels: presentation.levels,
                resultLabel: labels.lessonCount(count),
                onChanged: () => setState(() {}),
                searchInToolbar: widget.searchInToolbar,
              ),
            ),
          ),
          if (chapterEntries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _emptyResults(context),
            )
          else
            // 单一虚拟化 SliverList：2180 章也只在视口内构建可见的几行，
            // 不再为每章 eager 创建标题与卡片网格 sliver。
            _VirtualizedTutorialSliver(
              chapterEntries: chapterEntries,
              cardBuilder: (context, lesson) => _LargeScreenContentGridCard(
                key: ValueKey(lesson.id),
                icon: Icons.menu_book_outlined,
                title: lesson.title,
                language: _contentLanguage(lesson.type, lesson.language),
                levelLabel: labels.level(lesson.level),
                summary: lesson.summary,
                previewCode: lesson.code,
                action: _LessonTryButton(
                  onPressed: () => _openLesson(context, lesson),
                ),
                onTap: () => _openLesson(context, lesson),
              ),
            ),
        ],
      );
    }
    return _ContentList.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      itemCount: rows.isEmpty ? 2 : rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _ContentFilterBar(
            selection: _filter,
            languages: presentation.languages,
            levels: presentation.levels,
            resultLabel: labels.lessonCount(count),
            onChanged: () => setState(() {}),
            searchInToolbar: widget.searchInToolbar,
          );
        }
        if (rows.isEmpty) return _emptyResults(context);
        final row = rows[index - 1];
        final lesson = row.lesson;
        if (lesson == null) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            // 章名和课名常常一样，用说明的字号，不抢下面那行的标题。
            child: Text(
              row.chapter.title,
              style: PageText.caption(
                context,
              )?.copyWith(fontWeight: FontWeight.w600),
            ),
          );
        }
        return _ContentRowTile(
          first: rows[index - 2].lesson == null,
          last: index == rows.length || rows[index].lesson == null,
          leading: const Icon(Icons.menu_book_outlined),
          title: _ContentTitle(
            title: lesson.title,
            language: _contentLanguage(lesson.type, lesson.language),
            wrap: true,
          ),
          subtitle: Text(
            lesson.summary,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _LessonPage(
                lesson: lesson,
                store: widget.store,
                auth: widget.auth,
                settings: widget.settings,
              ),
            ),
          ),
        );
      },
    );
  }

  void _openLesson(BuildContext context, TutorialLesson lesson) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _LessonPage(
          lesson: lesson,
          store: widget.store,
          auth: widget.auth,
          settings: widget.settings,
        ),
      ),
    );
  }

  bool _matches(TutorialChapter chapter, TutorialLesson lesson) =>
      _filter.matches(
        language: _contentLanguage(lesson.type, lesson.language),
        level: lesson.level,
        text:
            '${chapter.title} ${lesson.title} ${lesson.summary} '
            '${lesson.concepts.join(' ')}',
      );
}

class _TutorialPresentation {
  const _TutorialPresentation({
    required this.lessons,
    required this.rows,
    required this.chapterEntries,
    required this.languages,
    required this.levels,
    required this.count,
  });

  final List<TutorialLesson> lessons;
  final List<({TutorialChapter chapter, TutorialLesson? lesson})> rows;
  final List<({TutorialChapter chapter, List<TutorialLesson> lessons})>
  chapterEntries;

  /// 已去重（出现序、无空值），滤芯栏直接取用。
  final List<String> languages;

  /// 已去重（小写、出现序、无空值），滤芯栏直接取用。
  final List<String> levels;
  final int count;
}

class _ExampleCodeList extends StatefulWidget {
  const _ExampleCodeList({
    required this.items,
    this.store,
    this.auth,
    this.settings,
    this.examples,
    this.selection,
    this.searchInToolbar = false,
  });

  final List<ExampleCode> items;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;
  final ExampleCodeStore? examples;

  /// 合并页传入的共用筛选状态。为 null 时该页自己持有，即旧页面的行为。
  ///
  /// 共用状态归调用方所有。本组件不得 dispose 它。
  final _ContentFilterSelection? selection;

  /// 搜索框已在顶栏的折叠搜索里。筛选栏不再放第二个输入框。
  final bool searchInToolbar;

  @override
  State<_ExampleCodeList> createState() => _ExampleCodeListState();
}

class _ExampleCodeListState extends State<_ExampleCodeList> {
  late final _ContentFilterSelection _ownFilter = _ContentFilterSelection();

  _ContentFilterSelection get _filter => widget.selection ?? _ownFilter;

  /// 卡片上的一键导入需要项目、账号与设置三者齐全，与详情页一致。
  bool get _canImport =>
      widget.store != null && widget.auth != null && widget.settings != null;

  void _openExample(BuildContext context, ExampleCode example) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExampleDetailPage(
          example: example,
          store: widget.store,
          auth: widget.auth,
          settings: widget.settings,
          examples: widget.examples,
        ),
      ),
    );
  }

  List<ExampleCode>? _presentationSource;
  _ContentFilterSelection? _presentationFilter;
  String _presentationQuery = '';
  String? _presentationLanguage;
  String? _presentationLevel;
  _ExamplePresentation? _presentation;

  @override
  void dispose() {
    _ownFilter.dispose();
    super.dispose();
  }

  _ExamplePresentation _resolvePresentation() {
    final filter = _filter;
    final query = filter.query.text;
    final cached = _presentation;
    if (cached != null &&
        identical(widget.items, _presentationSource) &&
        identical(filter, _presentationFilter) &&
        _presentationQuery == query &&
        _presentationLanguage == filter.language &&
        _presentationLevel == filter.level) {
      return cached;
    }
    final resolved = _ExamplePresentation(
      items: widget.items
          .where(
            (example) => filter.matches(
              language: _contentLanguage(example.type, example.language),
              level: example.level,
              text:
                  '${example.title} ${example.summary} ${example.concepts.join(' ')}',
            ),
          )
          .toList(growable: false),
      // 与教程 memo 同一规则：languages/levels 在这里去重缓存。
      languages: _dedupeContentLanguages([
        for (final example in widget.items)
          _contentLanguage(example.type, example.language),
      ]),
      levels: _dedupeContentLevels([
        for (final example in widget.items) example.level,
      ]),
    );
    _presentationSource = widget.items;
    _presentationFilter = filter;
    _presentationQuery = query;
    _presentationLanguage = filter.language;
    _presentationLevel = filter.level;
    return _presentation = resolved;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final labels = _ContentLabels(context);
    final presentation = _resolvePresentation();
    final items = presentation.items;
    if (LargeScreenScope.maybeOf(context) != null) {
      return _LargeScreenContentList(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
            sliver: SliverToBoxAdapter(
              child: _ContentFilterBar(
                selection: _filter,
                languages: presentation.languages,
                levels: presentation.levels,
                resultLabel: l10n.examplesCount(items.length),
                onChanged: () => setState(() {}),
                searchInToolbar: widget.searchInToolbar,
              ),
            ),
          ),
          if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _emptyResults(context),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
              sliver: _largeScreenCardGrid(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final example = items[index];
                  return _LargeScreenContentGridCard(
                    key: ValueKey(example.id),
                    icon: Icons.code_outlined,
                    title: example.title,
                    language: _contentLanguage(example.type, example.language),
                    levelLabel: labels.level(example.level),
                    summary: example.summary,
                    previewCode: example.code,
                    action: _canImport
                        ? _ImportExampleButton(
                            example: example,
                            store: widget.store!,
                            auth: widget.auth!,
                            settings: widget.settings!,
                          )
                        : null,
                    onTap: () => _openExample(context, example),
                  );
                },
              ),
            ),
        ],
      );
    }
    return _ContentList.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      itemCount: items.isEmpty ? 2 : items.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _ContentFilterBar(
            selection: _filter,
            languages: presentation.languages,
            levels: presentation.levels,
            resultLabel: l10n.examplesCount(items.length),
            onChanged: () => setState(() {}),
            searchInToolbar: widget.searchInToolbar,
          );
        }
        if (items.isEmpty) return _emptyResults(context);
        final example = items[index - 1];
        return _ContentRowTile(
          first: index == 1,
          last: index == items.length,
          leading: const Icon(Icons.code_outlined),
          title: _ContentTitle(
            title: example.title,
            language: _contentLanguage(example.type, example.language),
            wrap: true,
          ),
          subtitle: Text(
            example.summary,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ExampleDetailPage(
                example: example,
                store: widget.store,
                auth: widget.auth,
                settings: widget.settings,
                examples: widget.examples,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ExamplePresentation {
  const _ExamplePresentation({
    required this.items,
    required this.languages,
    required this.levels,
  });

  final List<ExampleCode> items;

  /// 已去重（出现序、无空值），滤芯栏直接取用。
  final List<String> languages;

  /// 已去重（小写、出现序、无空值），滤芯栏直接取用。
  final List<String> levels;
}

/// 语言选项去重：保留出现顺序，丢空值。与滤芯栏原 `toSet()` 语义一致。
List<String> _dedupeContentLanguages(List<String> values) => [
  for (final value in values)
    if (value.isNotEmpty) value,
].toSet().toList(growable: false);

/// 难度选项去重：小写、保留出现顺序、丢空值。与滤芯栏原处理一致。
List<String> _dedupeContentLevels(List<String> values) => values
    .map((value) => value.trim().toLowerCase())
    .where((value) => value.isNotEmpty)
    .toSet()
    .toList(growable: false);

String _contentLanguage(String type, String language) =>
    languageKey(language.trim().isEmpty ? type : language);

/// 示例代码的一次加载结果。
class _ExampleCatalog {
  const _ExampleCatalog({required this.items, this.savedUnavailable = false});

  final List<ExampleCode> items;

  /// 本地已保存的示例读不出来。页面继续用随包目录，并提示一次。
  final bool savedUnavailable;
}

/// 教程页和示例代码页共用的示例加载：随包目录 + 本地保存 + 产品过滤。
///
/// 合并后两段内容走同一条路径。各自的过滤规则不会再漂移。
Future<_ExampleCatalog> _loadExampleCatalog({
  required ContentRepository repository,
  required String language,
  ExampleCodeStore? store,
}) async {
  final bundled = await LocalContentAdapter.loadExamples(
    repository: repository,
    language: language,
    productKey: StudioProfile.current?.productKey,
  );
  var savedUnavailable = false;
  try {
    await store?.load(defaults: bundled);
  } on FileSystemException {
    savedUnavailable = true;
  }
  final key = StudioProfile.current?.productKey;
  final allowed = key == null || key == StudioProductCatalog.qfliStudioKey
      ? null
      : ContentProductTypes.byProduct[key];
  final all = store?.items ?? bundled;
  // 主 App 自己没有课程：`language` 等于产品 id 时返回各语言产品的合集，
  // 交给页面筛选器。语言产品页面传的是内容语言，照常再筛一遍。
  if (key == StudioProductCatalog.qfliStudioKey &&
      language.trim().toLowerCase() == key) {
    return _ExampleCatalog(
      items: all.toList(growable: false),
      savedUnavailable: savedUnavailable,
    );
  }
  return _ExampleCatalog(
    items: all
        .where(
          (example) => allowed == null
              ? (example.language.isEmpty ? example.type : example.language)
                        .trim()
                        .toLowerCase() ==
                    language.trim().toLowerCase()
              : allowed.contains(languageKey(example.type)),
        )
        .toList(growable: false),
    savedUnavailable: savedUnavailable,
  );
}

void _showSavedExamplesUnavailable(BuildContext context) =>
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(StudioLocalizations.of(context).savedExamplesUnavailable),
      ),
    );

class _ContentFilterSelection {
  final query = TextEditingController();
  String? language;
  String? level;

  bool get active => query.text.isNotEmpty || language != null || level != null;

  bool matches({
    required String language,
    required String level,
    required String text,
  }) {
    if (this.language != null && this.language != language) return false;
    if (this.level != null && this.level != level.trim().toLowerCase()) {
      return false;
    }
    final words = query.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final searchable = '$text ${languageLabel(language)}'.toLowerCase();
    return words.every(searchable.contains);
  }

  void reset() {
    query.clear();
    language = null;
    level = null;
  }

  void dispose() => query.dispose();
}

class _ContentFilterBar extends StatelessWidget {
  const _ContentFilterBar({
    required this.selection,
    required this.languages,
    required this.levels,
    required this.resultLabel,
    required this.onChanged,
    this.searchInToolbar = false,
  });

  final _ContentFilterSelection selection;

  /// 已去重的语言选项（出现序、无空值）。
  final List<String> languages;

  /// 已去重的难度选项（小写、出现序、无空值）。
  final List<String> levels;
  final String resultLabel;
  final VoidCallback onChanged;

  /// 顶栏的折叠搜索已经提供输入框。筛选栏只留语言栏、难度栏和统计行。
  final bool searchInToolbar;

  @override
  Widget build(BuildContext context) {
    final labels = _ContentLabels(context);
    // presentations 已在 memo 里去重，滤芯栏直接取用，不再逐 build toSet。
    final languageChoices = languages;
    final levelChoices = levels;
    final queryField = searchInToolbar
        ? null
        : TextField(
            key: const ValueKey('content-query'),
            controller: selection.query,
            onChanged: (_) => onChanged(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: labels.search,
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(
                borderRadius: QfliTokens.radiusAll,
              ),
              suffixIcon: selection.query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: labels.clear,
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        selection.query.clear();
                        onChanged();
                      },
                    ),
            ),
          );
    final languageRow = languageChoices.isEmpty
        ? null
        : _SingleLineChipRow(
            key: const ValueKey('content-language-row'),
            children: [
              _filterChip(
                context,
                key: const ValueKey('content-language-all'),
                label: StudioLocalizations.of(context).allLanguages,
                selected: selection.language == null,
                onSelected: (_) {
                  selection.language = null;
                  onChanged();
                },
              ),
              for (final language in languageChoices)
                _filterChip(
                  context,
                  key: ValueKey('content-language-$language'),
                  label: languageLabel(language),
                  selected: selection.language == language,
                  onSelected: (_) {
                    selection.language = language;
                    onChanged();
                  },
                ),
            ],
          );
    final levelChips = [
      _filterChip(
        context,
        key: const ValueKey('content-level-all'),
        label: labels.allLevels,
        selected: selection.level == null,
        onSelected: (_) {
          selection.level = null;
          onChanged();
        },
      ),
      for (final level in levelChoices)
        _filterChip(
          context,
          key: ValueKey('content-level-$level'),
          label: labels.level(level),
          selected: selection.level == level,
          onSelected: (_) {
            selection.level = level;
            onChanged();
          },
        ),
    ];
    final levelRow = levelChoices.isEmpty
        ? null
        : _SingleLineChipRow(
            key: const ValueKey('content-level-row'),
            children: levelChips,
          );
    // 桌面合并条里难度芯片不换行也不滚动：直接取固有宽度，避免横向滚动视口
    // 在 Row 里拿到无界宽度。
    final compactLevelRow = levelChoices.isEmpty
        ? null
        : Row(
            key: const ValueKey('content-level-row'),
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, chip) in levelChips.indexed) ...[
                if (index > 0) SizedBox(width: PageChipStyle.gap(context)),
                chip,
              ],
            ],
          );
    if (LargeScreenScope.maybeOf(context) != null) {
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 760) {
            return _desktopFilterRow(
              context,
              labels: labels,
              queryField: queryField,
              languageRow: languageRow,
              levelRow: compactLevelRow,
            );
          }
          return _stackedFilterColumn(
            context,
            labels: labels,
            queryField: queryField,
            languageRow: languageRow,
            levelRow: levelRow,
            padding: const EdgeInsets.symmetric(vertical: 8),
          );
        },
      );
    }
    return _stackedFilterColumn(
      context,
      labels: labels,
      queryField: queryField,
      languageRow: languageRow,
      levelRow: levelRow,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    );
  }

  /// 桌面宽屏的合并过滤条：查询框、语言行、难度行、统计与重置在同一行。
  Widget _desktopFilterRow(
    BuildContext context, {
    required _ContentLabels labels,
    required Widget? queryField,
    required Widget? languageRow,
    required Widget? levelRow,
  }) {
    final tokens = qfliTokens(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          if (queryField != null) ...[
            SizedBox(width: 240, child: queryField),
            const SizedBox(width: 12),
          ],
          if (languageRow != null) Expanded(child: languageRow),
          if (levelRow != null) ...[
            Container(
              width: 1,
              height: 22,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: tokens.line,
            ),
            levelRow,
          ],
          if (languageRow == null && levelRow == null) const Spacer(),
          const SizedBox(width: 12),
          Text(
            resultLabel,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.mute),
          ),
          if (selection.active) ...[
            const SizedBox(width: 4),
            TextButton.icon(
              key: const ValueKey('content-reset'),
              icon: const Icon(Icons.filter_alt_off_outlined),
              label: Text(labels.reset),
              onPressed: () {
                selection.reset();
                onChanged();
              },
            ),
          ],
        ],
      ),
    );
  }

  /// 手机与窄桌面的纵向过滤栏：查询框、语言行、难度行和统计行依次排列。
  Widget _stackedFilterColumn(
    BuildContext context, {
    required _ContentLabels labels,
    required Widget? queryField,
    required Widget? languageRow,
    required Widget? levelRow,
    required EdgeInsetsGeometry padding,
  }) {
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (queryField != null) queryField,
          if (languageRow != null) ...[const SizedBox(height: 10), languageRow],
          if (levelRow != null) ...[const SizedBox(height: 4), levelRow],
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: 8,
            overflowSpacing: 4,
            children: [
              Text(resultLabel, style: PageText.caption(context)),
              if (selection.active)
                TextButton.icon(
                  key: const ValueKey('content-reset'),
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  label: Text(labels.reset),
                  onPressed: () {
                    selection.reset();
                    onChanged();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 语言和难度的筛选条，样子跟首页一致（[PageChipStyle]）。
ChoiceChip _filterChip(
  BuildContext context, {
  required Key key,
  required String label,
  required bool selected,
  required ValueChanged<bool> onSelected,
}) {
  final style = PageChipStyle.of(context, selected: selected);
  return ChoiceChip(
    key: key,
    label: Text(label),
    selected: selected,
    onSelected: onSelected,
    showCheckmark: style.showCheckmark,
    checkmarkColor: style.checkmarkColor,
    elevation: 0,
    pressElevation: 0,
    labelStyle: style.label,
    labelPadding: const EdgeInsets.symmetric(horizontal: 7),
    padding: style.padding,
    selectedColor: style.selectedColor,
    backgroundColor: style.background,
    surfaceTintColor: Colors.transparent,
    side: style.side,
    shape: QfliTokens.shape,
    visualDensity: VisualDensity.compact,
  );
}

/// 单行横向滚动的芯片栏（R6）。
///
/// 芯片再多也只占一行。超出部分横向滑动，不折行铺满屏幕。
class _SingleLineChipRow extends StatelessWidget {
  const _SingleLineChipRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // Row 不会折行。芯片再多也只有一行，超出部分横向滑动。
    // 高度跟随文字缩放，行数不增加。
    scrollDirection: Axis.horizontal,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) SizedBox(width: PageChipStyle.gap(context)),
          child,
        ],
      ],
    ),
  );
}

Widget _emptyResults(BuildContext context) => Padding(
  key: const ValueKey('content-no-results'),
  padding: const EdgeInsets.all(24),
  child: Text(_ContentLabels(context).noResults, textAlign: TextAlign.center),
);

/// One row of the list block: only the block's outer corners are rounded, with
/// a 2px gap between rows.
class _ContentRowTile extends StatelessWidget {
  const _ContentRowTile({
    required this.first,
    required this.last,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  final bool first;
  final bool last;
  final Widget leading;
  final Widget title;
  final Widget subtitle;
  final Widget trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: PageListBlock.gap / 2,
      ),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: PageListBlock.radius(first: first, last: last),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          titleTextStyle: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
          subtitleTextStyle: PageText.caption(context),
          leading: leading,
          title: title,
          subtitle: subtitle,
          trailing: trailing,
          onTap: onTap,
        ),
      ),
    );
  }
}

class _ContentTitle extends StatelessWidget {
  const _ContentTitle({
    required this.title,
    required this.language,
    this.wrap = false,
  });

  final String title;
  final String language;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final titleText = Text(title, maxLines: 2, overflow: TextOverflow.ellipsis);
    // Small labels under 24dp read as plain mint text, not a capsule.
    final badge = LanguageBadge(language: language, size: 22, filled: false);
    if (wrap) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (language.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: badge,
            ),
          titleText,
        ],
      );
    }
    return Row(
      children: [
        if (language.isNotEmpty) ...[badge, const SizedBox(width: 8)],
        Expanded(child: titleText),
      ],
    );
  }
}

class _ContentLabels {
  _ContentLabels(BuildContext context)
    : chinese = Localizations.localeOf(context).languageCode == 'zh';

  final bool chinese;
  String get search =>
      chinese ? '搜索标题、简介或知识点' : 'Search titles, summaries or concepts';
  String get clear => chinese ? '清除搜索' : 'Clear search';
  String get allLevels => chinese ? '全部难度' : 'All levels';
  String get reset => chinese ? '重置筛选' : 'Reset filters';
  String get noResults => chinese
      ? '没有符合条件的内容，请调整或重置筛选。'
      : 'No matching content. Adjust or reset the filters.';
  String lessonCount(int count) => chinese ? '共 $count 课' : '$count lessons';
  String level(String level) => switch (level) {
    'beginner' => chinese ? '入门' : 'Beginner',
    'intermediate' => chinese ? '进阶' : 'Intermediate',
    'advanced' => chinese ? '高级' : 'Advanced',
    _ => level,
  };
}

class ExampleDetailPage extends StatefulWidget {
  const ExampleDetailPage({
    super.key,
    required this.example,
    this.store,
    this.auth,
    this.settings,
    this.examples,
  });

  final ExampleCode example;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;
  final ExampleCodeStore? examples;

  @override
  State<ExampleDetailPage> createState() => _ExampleDetailPageState();
}

class _ExampleDetailPageState extends State<ExampleDetailPage> {
  late final TextEditingController _code;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final saved = widget.examples?.items.firstWhere(
      (example) => example.id == widget.example.id,
      orElse: () => widget.example,
    );
    _code = TextEditingController(text: saved?.code ?? widget.example.code);
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: _ContentTitle(
          title: widget.example.title,
          language: _contentLanguage(
            widget.example.type,
            widget.example.language,
          ),
        ),
      ),
      body: _ContentList(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(widget.example.summary),
          const SizedBox(height: 16),
          CodeSnippet(
            example: widget.example,
            controller: _code,
            store: widget.store,
            auth: widget.auth,
            settings: widget.settings,
          ),
          const SizedBox(height: 16),
          Text(l10n.expectedOutput),
          const SizedBox(height: 6),
          SelectableText(widget.example.output),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              IconButton.filledTonal(
                tooltip: l10n.restoreDefault,
                onPressed: _saving ? null : _reset,
                icon: const Icon(Icons.restore),
              ),
              IconButton.filledTonal(
                tooltip: l10n.saveExample,
                onPressed: widget.examples == null || _saving ? null : _save,
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _reset() => setState(
    () => _code.text =
        widget.examples?.bundledExample(widget.example.id)?.code ??
        widget.example.code,
  );

  Future<void> _save() async {
    final store = widget.examples;
    if (_saving || store == null) return;
    final example = widget.example.copyWith(code: _code.text);
    setState(() => _saving = true);
    try {
      await store.upsert(example);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(StudioLocalizations.of(context).exampleSaved)),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _LessonPage extends StatelessWidget {
  const _LessonPage({
    required this.lesson,
    this.store,
    this.auth,
    this.settings,
  });

  final TutorialLesson lesson;
  final ProjectStore? store;
  final AuthStore? auth;
  final SettingsStore? settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = StudioLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: _ContentTitle(
          title: lesson.title,
          language: _contentLanguage(lesson.type, lesson.language),
        ),
      ),
      body: _ContentList(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(lesson.summary, style: theme.textTheme.titleMedium),
          if (lesson.objective.trim().isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(l10n.objective, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(lesson.objective),
          ],
          if (lesson.prerequisites.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(l10n.prerequisites, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            for (final item in lesson.prerequisites) _BulletLine(text: item),
          ],
          const SizedBox(height: 12),
          Text(lesson.explain),
          const SizedBox(height: 20),
          Text(l10n.sampleCode, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          CodeSnippet(
            example: ExampleCode(
              id: lesson.id,
              type: lesson.type,
              language: lesson.language,
              level: lesson.level,
              title: lesson.title,
              summary: lesson.summary,
              code: lesson.code,
              output: lesson.output,
              sourceLessonId: lesson.id,
              concepts: lesson.concepts,
              inputFixtures: lesson.inputFixtures,
            ),
            store: store,
            auth: auth,
            settings: settings,
          ),
          const SizedBox(height: 16),
          Text(l10n.expectedOutput, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SelectableText(lesson.output),
          if (lesson.pitfalls.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(l10n.pitfalls, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            for (final item in lesson.pitfalls)
              _BulletLine(text: item, error: true),
          ],
          if (lesson.tasks.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(l10n.practice, style: theme.textTheme.titleMedium),
            for (final task in lesson.tasks)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.task_alt_outlined),
                title: Text(task.prompt),
                subtitle: Text(
                  '${l10n.hint(task.hint)}\n${l10n.reference(task.answer)}',
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// A single bulleted line used for prerequisites and pitfalls.
class _BulletLine extends StatelessWidget {
  const _BulletLine({required this.text, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: 8),
            child: Icon(
              error ? Icons.warning_amber_outlined : Icons.check_circle_outline,
              size: 16,
              color: error
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary,
            ),
          ),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

Widget _largeScreenCardGrid({
  required int itemCount,
  required IndexedWidgetBuilder itemBuilder,
}) => Builder(
  builder: (context) {
    const minCardWidth = 360.0;
    const spacing = 12.0;
    final textTheme = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double extraLineHeight(TextStyle? style, double fallbackSize) {
      final size = style?.fontSize ?? fallbackSize;
      return (scaler.scale(size) - size).clamp(0.0, double.infinity) *
          (style?.height ?? 1.5);
    }

    // Keep normal card geometry and reserve the enlarged badge/tag row, title,
    // two summary lines, three code lines and the CTA label without reducing
    // the user's text scale.
    final extraTextHeight =
        extraLineHeight(textTheme.labelSmall, 12) +
        extraLineHeight(textTheme.titleSmall, 14) +
        2 * extraLineHeight(textTheme.bodySmall, 12.5) +
        3 * extraLineHeight(_codePreviewStyle, 11.5) +
        extraLineHeight(textTheme.labelLarge, 13.5);
    // 与 _VirtualizedTutorialSliver 同一做法：宽度没变就交回同一个网格，
    // 可见的卡片不跟着滚动重建。
    double? builtExtent;
    Widget? builtGrid;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final current = builtGrid;
        if (current != null && builtExtent == constraints.crossAxisExtent) {
          return current;
        }
        builtExtent = constraints.crossAxisExtent;
        final crossAxisCount =
            ((constraints.crossAxisExtent + spacing) / (minCardWidth + spacing))
                .floor()
                .clamp(1, 2)
                .toInt();
        return builtGrid = SliverGrid(
          delegate: SliverChildBuilderDelegate(
            itemBuilder,
            childCount: itemCount,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisExtent: 280 + extraTextHeight,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
          ),
        );
      },
    );
  },
);

/// The code preview text style: bundled editor mono at a reading size.
const _codePreviewStyle = TextStyle(
  fontFamily: EditorFonts.bundledFamily,
  fontFamilyFallback: EditorFonts.fallbacks,
  fontSize: 11.5,
  height: 1.45,
);

/// 教程卡片行：等宽的卡片 1（左）与卡片 2（右，单列或本章收尾时缺省）。
typedef _TutorialCardRow = ({TutorialLesson first, TutorialLesson? second});

/// 教程段的虚拟行：章节标题行，或一排一到两张课程卡片。
sealed class _TutorialVirtualRow {
  const _TutorialVirtualRow();
}

class _TutorialChapterRow extends _TutorialVirtualRow {
  const _TutorialChapterRow(this.chapter);

  final TutorialChapter chapter;
}

class _TutorialCardsRow extends _TutorialVirtualRow {
  const _TutorialCardsRow(
    this.cards, {
    required this.isChapterHead,
    required this.isChapterTail,
  });

  final _TutorialCardRow cards;

  /// 本章第一排卡片。行顶不加 12 间距（标题行底部已留 8）。
  final bool isChapterHead;

  /// 本章最后一排卡片。行底补上原来的 16 章间距。
  final bool isChapterTail;
}

/// 虚拟化 sliver 一次布局算出的几何。
class _TutorialGridGeometry {
  const _TutorialGridGeometry({
    required this.crossAxisCount,
    required this.cardWidth,
    required this.cardHeight,
  });

  final int crossAxisCount;
  final double cardWidth;
  final double cardHeight;
}

/// 把章节列表预计算成虚拟行。每章一行标题，卡片按列数并排成行。
List<_TutorialVirtualRow> _buildTutorialVirtualRows(
  List<({TutorialChapter chapter, List<TutorialLesson> lessons})> entries,
  int crossAxisCount,
) {
  final rows = <_TutorialVirtualRow>[];
  for (final entry in entries) {
    rows.add(_TutorialChapterRow(entry.chapter));
    final cardRowCount =
        (entry.lessons.length + crossAxisCount - 1) ~/ crossAxisCount;
    for (var rowIndex = 0; rowIndex < cardRowCount; rowIndex++) {
      final firstIndex = rowIndex * crossAxisCount;
      final secondIndex = firstIndex + 1;
      rows.add(
        _TutorialCardsRow(
          (
            first: entry.lessons[firstIndex],
            second: crossAxisCount == 2 && secondIndex < entry.lessons.length
                ? entry.lessons[secondIndex]
                : null,
          ),
          isChapterHead: rowIndex == 0,
          isChapterTail: rowIndex == cardRowCount - 1,
        ),
      );
    }
  }
  return rows;
}

/// 教程段桌面的单一虚拟化 Sliver。
///
/// 一个 `SliverLayoutBuilder` 算出列数与卡片几何，一个 `SliverList`
/// 只构建视口内可见的约几行；2180 章的目录也不会 eager 创建数千个
/// sliver。行内视觉与逐章网格版逐点一致：同样的章节标题、同样的
/// minCardWidth 360、间距 12、圆角 8、1px 边框、代码预览与试一试按钮。
class _VirtualizedTutorialSliver extends StatelessWidget {
  const _VirtualizedTutorialSliver({
    required this.chapterEntries,
    required this.cardBuilder,
  });

  final List<({TutorialChapter chapter, List<TutorialLesson> lessons})>
  chapterEntries;

  /// 构建一张课程卡片；与示例段网格里的卡片是同一个组件。
  final Widget Function(BuildContext context, TutorialLesson lesson)
  cardBuilder;

  @override
  Widget build(BuildContext context) {
    const minCardWidth = 360.0;
    const spacing = 12.0;
    final chapterStyle = PageText.group(context);
    final textTheme = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double extraLineHeight(TextStyle? style, double fallbackSize) {
      final size = style?.fontSize ?? fallbackSize;
      return (scaler.scale(size) - size).clamp(0.0, double.infinity) *
          (style?.height ?? 1.5);
    }

    // 与 _largeScreenCardGrid 同一套文字缩放预留：徽标/标签行、标题、
    // 两行摘要、三行代码与按钮字号各按放大后的行高加高。
    final extraTextHeight =
        extraLineHeight(textTheme.labelSmall, 12) +
        extraLineHeight(textTheme.titleSmall, 14) +
        2 * extraLineHeight(textTheme.bodySmall, 12.5) +
        3 * extraLineHeight(_codePreviewStyle, 11.5) +
        extraLineHeight(textTheme.labelLarge, 13.5);
    // 滚动的每一帧约束都会变，但列表只跟宽度有关。宽度没变就交回同一个
    // 列表，可见的卡片不跟着滚动重建。主题和字号变了会重跑整个 build。
    double? builtExtent;
    Widget? builtList;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final current = builtList;
        if (current != null && builtExtent == constraints.crossAxisExtent) {
          return current;
        }
        builtExtent = constraints.crossAxisExtent;
        final paintWidth = (constraints.crossAxisExtent - 44).clamp(
          0.0,
          double.infinity,
        );
        final crossAxisCount =
            ((paintWidth + spacing) / (minCardWidth + spacing))
                .floor()
                .clamp(1, 2)
                .toInt();
        final rows = _buildTutorialVirtualRows(chapterEntries, crossAxisCount);
        final cardWidth =
            ((paintWidth - spacing * (crossAxisCount - 1)) / crossAxisCount)
                .clamp(0.0, double.infinity);
        final geometry = _TutorialGridGeometry(
          crossAxisCount: crossAxisCount,
          cardWidth: cardWidth,
          cardHeight: 280 + extraTextHeight,
        );
        return builtList = SliverList.builder(
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            return switch (row) {
              _TutorialChapterRow(:final chapter) => Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 8),
                child: Text(chapter.title, style: chapterStyle),
              ),
              _TutorialCardsRow() => _cardsRow(context, row, geometry),
            };
          },
        );
      },
    );
  }

  /// 一排等宽卡片：一到两张，右侧缺省时留空占位，高度与网格行一致。
  Widget _cardsRow(
    BuildContext context,
    _TutorialCardsRow row,
    _TutorialGridGeometry geometry,
  ) {
    final second = row.cards.second;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        row.isChapterHead ? 0 : 12,
        22,
        row.isChapterTail ? 16 : 0,
      ),
      child: SizedBox(
        height: geometry.cardHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: geometry.cardWidth,
              height: geometry.cardHeight,
              child: cardBuilder(context, row.cards.first),
            ),
            if (geometry.crossAxisCount == 2) ...[
              const SizedBox(width: 12),
              if (second != null)
                SizedBox(
                  width: geometry.cardWidth,
                  height: geometry.cardHeight,
                  child: cardBuilder(context, second),
                )
              else
                SizedBox(width: geometry.cardWidth),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _largeScreenPageBody(BuildContext context, String title, Widget child) {
  if (LargeScreenScope.maybeOf(context) == null) return child;
  return Column(
    children: [
      _LargeScreenPageHeader(title: title),
      Expanded(child: child),
    ],
  );
}

/// The tutorial center's one-piece desktop header: page title on the left,
/// the section capsule next to it and a compact search control on the right.
/// Replaces the stacked title bar plus full-width tab row on wide windows.
class _LargeScreenTutorialHeader extends StatelessWidget {
  const _LargeScreenTutorialHeader({
    required this.title,
    required this.tutorialLabel,
    required this.examplesLabel,
    required this.selectedIndex,
    required this.onSelectSection,
    required this.searchControl,
  });

  final String title;
  final String tutorialLabel;
  final String examplesLabel;
  final int selectedIndex;
  final ValueChanged<int> onSelectSection;
  final Widget searchControl;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
    child: Row(
      children: [
        Text(title, style: PageText.title(context)),
        const SizedBox(width: 16),
        _SectionCapsule(
          tutorialLabel: tutorialLabel,
          examplesLabel: examplesLabel,
          selectedIndex: selectedIndex,
          onSelected: onSelectSection,
        ),
        const Spacer(),
        searchControl,
      ],
    ),
  );
}

/// The two-section capsule switcher of the merged tutorial page.
///
/// An outlined track with two segments; the selected one is sunk with ink text,
/// like the home filters. It drives the same selection callback as the phone tab
/// row, so both keep-alive sections stay untouched.
class _SectionCapsule extends StatelessWidget {
  const _SectionCapsule({
    required this.tutorialLabel,
    required this.examplesLabel,
    required this.selectedIndex,
    required this.onSelected,
  });

  final String tutorialLabel;
  final String examplesLabel;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        border: Border.all(color: tokens.line),
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _segment(
            context,
            key: TutorialCenterPage.tutorialSectionKey,
            label: tutorialLabel,
            selected: selectedIndex == TutorialCenterSection.tutorial.index,
            onTap: () => onSelected(TutorialCenterSection.tutorial.index),
          ),
          _segment(
            context,
            key: TutorialCenterPage.examplesSectionKey,
            label: examplesLabel,
            selected: selectedIndex == TutorialCenterSection.examples.index,
            onTap: () => onSelected(TutorialCenterSection.examples.index),
          ),
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context, {
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final tokens = qfliTokens(context);
    return InkWell(
      key: key,
      borderRadius: QfliTokens.radiusAll,
      hoverColor: workbenchColors(context).hoverOverlay,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? tokens.sunk : Colors.transparent,
          borderRadius: QfliTokens.radiusAll,
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: PageChipStyle.of(context, selected: selected).label,
        ),
      ),
    );
  }
}

class _LargeScreenPageHeader extends StatelessWidget {
  const _LargeScreenPageHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
    child: Text(title, style: PageText.title(context)),
  );
}

class _LargeScreenContentList extends StatelessWidget {
  const _LargeScreenContentList({required this.slivers});

  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1100),
      child: CustomScrollView(slivers: slivers),
    ),
  );
}

/// 桌面内容卡片：1px 细边框、圆角 8、卡片色底，悬停柔和高亮。
///
/// 教程课与示例代码共用同一副骨架：语言徽标与难度标签行、标题、一句话
/// 摘要、等宽字体代码预览块（含复制与运行入口），底部是一键操作按钮。
class _LargeScreenContentGridCard extends StatelessWidget {
  const _LargeScreenContentGridCard({
    super.key,
    required this.icon,
    required this.title,
    required this.language,
    required this.levelLabel,
    required this.summary,
    this.previewCode,
    this.action,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String language;

  /// 已本地化的难度标签；为空则不显示。
  final String levelLabel;
  final String summary;

  /// 卡片内的代码预览；为空则不显示预览块。
  final String? previewCode;

  /// 底部主操作（导入示例、试一试）；为空时底部只有展开箭头。
  final Widget? action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final preview = previewCode;
    return Card.filled(
      color: tokens.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: QfliTokens.radiusAll,
        side: BorderSide(color: tokens.line),
      ),
      child: InkWell(
        onTap: onTap,
        hoverColor: workbenchColors(context).hoverOverlay,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    // 徽标与标签整组过宽时横向滑动，永不顶破卡片。
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (language.isNotEmpty)
                            LanguageBadge(
                              language: language,
                              size: 20,
                              filled: false,
                            ),
                          if (levelLabel.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            _LevelTag(label: levelLabel),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    icon,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (preview != null && preview.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                _CardCodePreview(code: preview, onOpen: onTap),
              ],
              const Spacer(),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (action != null)
                    Expanded(
                      // 主操作按钮过宽时横向滑动，2x 字号下也不顶破卡片。
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: action,
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 难度标签：高度不到 24 的小标签不画底和边框，只用字的颜色。
class _LevelTag extends StatelessWidget {
  const _LevelTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return SizedBox(
      height: 20,
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontSize: LanguageBadge.labelFontSize,
            height: 1.1,
            color: tokens.mute,
          ),
        ),
      ),
    );
  }
}

/// 卡片内的代码预览块：sunk 底色、1px 细边框、等宽字体，头部是复制/运行
/// 入口（运行入口打开详情页的内联运行）。语言身份已在卡片头部徽标里。
class _CardCodePreview extends StatelessWidget {
  const _CardCodePreview({required this.code, required this.onOpen});

  final String code;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final l10n = StudioLocalizations.of(context);
    return Container(
      decoration: BoxDecoration(
        color: tokens.sunk,
        border: Border.all(color: tokens.line),
        borderRadius: QfliTokens.radiusAll,
      ),
      padding: const EdgeInsets.fromLTRB(10, 2, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Spacer(),
              _previewAction(
                context,
                icon: Icons.copy_outlined,
                tooltip: l10n.copyExample,
                onPressed: () => _copyContentCode(context, code),
              ),
              _previewAction(
                context,
                icon: Icons.play_arrow_outlined,
                tooltip: l10n.runExample,
                onPressed: onOpen,
              ),
            ],
          ),
          Text(
            code.trim(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: _codePreviewStyle.copyWith(color: tokens.ink),
          ),
        ],
      ),
    );
  }

  Widget _previewAction(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      padding: EdgeInsets.zero,
    );
  }
}

/// 教程卡片的「试一试」按钮：柔和 tonal 小按钮，打开课时详情。
class _LessonTryButton extends StatelessWidget {
  const _LessonTryButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.play_circle_outline, size: 16),
      label: Text(StudioLocalizations.of(context).tryIt),
      style: FilledButton.styleFrom(
        backgroundColor: tokens.tonal,
        foregroundColor: tokens.onTonal,
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: Theme.of(context).textTheme.labelLarge,
        visualDensity: VisualDensity.compact,
        shape: QfliTokens.shape,
      ),
    );
  }
}

/// 示例卡片的「导入新建项目」按钮：一屏里有很多个，所以用次按钮的薄荷
/// 底，不用实心绿。直接复用详情页的导入流程（与 [CodeSnippet] 同一条
/// 验证过的路径）。
class _ImportExampleButton extends StatefulWidget {
  const _ImportExampleButton({
    required this.example,
    required this.store,
    required this.auth,
    required this.settings,
  });

  final ExampleCode example;
  final ProjectStore store;
  final AuthStore auth;
  final SettingsStore settings;

  @override
  State<_ImportExampleButton> createState() => _ImportExampleButtonState();
}

class _ImportExampleButtonState extends State<_ImportExampleButton> {
  bool _importing = false;

  Future<void> _start() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await importExampleCode(
        context,
        example: widget.example,
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return FilledButton.icon(
      onPressed: _importing ? null : _start,
      icon: _importing
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.drive_file_move_outlined, size: 16),
      label: Text(StudioLocalizations.of(context).importExampleProject),
      style: FilledButton.styleFrom(
        backgroundColor: tokens.tonal,
        foregroundColor: tokens.onTonal,
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: Theme.of(context).textTheme.labelLarge,
        visualDensity: VisualDensity.compact,
        shape: QfliTokens.shape,
      ),
    );
  }
}

/// 复制卡片上的代码并给出与详情页一致的提示。
Future<void> _copyContentCode(BuildContext context, String code) async {
  await Clipboard.setData(ClipboardData(text: code));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(StudioLocalizations.of(context).exampleCopied)),
  );
}

class _ContentList extends StatelessWidget {
  const _ContentList({required this.padding, required this.children})
    : itemCount = null,
      itemBuilder = null;

  const _ContentList.builder({
    required this.padding,
    required this.itemCount,
    required this.itemBuilder,
  }) : children = null;

  final EdgeInsetsGeometry padding;
  final List<Widget>? children;
  final int? itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 960),
      child: itemBuilder == null
          ? ListView(padding: padding, children: children!)
          : ListView.builder(
              padding: padding,
              itemCount: itemCount,
              itemBuilder: itemBuilder!,
            ),
    ),
  );
}

class _LocalContentError extends StatelessWidget {
  const _LocalContentError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}

String _displayName(String language) {
  final profile = StudioProfile.current;
  if (profile?.isOffline == true) {
    return profile!.appTitle;
  }
  final product = StudioProductCatalog.forLanguage(language);
  return product == StudioProductCatalog.qfliStudio
      ? language.toUpperCase()
      : product;
}
