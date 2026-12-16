// Upstream source: Wenku8_Flutter rev ebcd7f1
//   lib/offline_widgets.dart (OfflineCachePage: ArchiveFeaturePage shell,
//     ArchiveSection '本地存储', cached-size caption, empty-copy placement)
//   lib/local_maintenance_page.dart (ContentPanel/list page rhythm)
// Mechanical substitutions:
// - Drama cards (`CachedDramaCard`, `DownloadTaskCard`) stay fqapp widgets:
//   episode-level download state has no upstream counterpart and this unit is
//   scoped to the page shell. The page now supplies the archive shell, section
//   header and empty state around them.
// - Bulk actions keep their existing keys and pause/resume/clear behaviour.
//   Archive groups them in a glass menu; classic restores the original three
//   AppBar buttons. Both presentations share this page's State and downloader.
// - Loading/error retain fqapp's store semantics; archive uses the shared
//   `FeatureError` treatment and classic uses the original CacheErrorState.
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/chapter_cache_store.dart' show formatCacheBytes;
import '../services/drama_download_store.dart';
import '../services/drama_downloader.dart';
import '../services/platform_capabilities.dart';
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/cache/cache_list_anchor.dart';
import '../widgets/cache/cache_page_widgets.dart';
import '../widgets/cache/cached_drama_widgets.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/wenku/wenku_ui.dart';

enum _CacheAction { pause, resume, clear }

/// 短剧离线缓存管理页（官方 DownloadManagementActivity 的「已下载」tab
/// 形态）：按剧聚合的卡片 + 集级明细 + 删除（单集/整剧/全部）+ 占用统计
/// + 全部暂停/继续；下载中任务实时来自 [DramaDownloader]。
///
/// v1 无自动淘汰（官方 cacheSize=0 同策略）：占用一目了然，空间靠用户
/// 手动清理；「可用空间」行需要磁盘余量 API，暂缺，见 manifest 待验项。
class CachedDramasPage extends StatefulWidget {
  const CachedDramasPage({super.key, this.store, this.downloader});

  final DramaDownloadStore? store;
  final DramaDownloader? downloader;

  @override
  State<CachedDramasPage> createState() => _CachedDramasPageState();
}

class _CachedDramasPageState extends State<CachedDramasPage> {
  late final DramaDownloadStore _store =
      widget.store ?? HiveDramaDownloadStore.instance;
  late final DramaDownloader _downloader =
      widget.downloader ?? DramaDownloader.instance;
  List<CachedDramaSummary> _dramas = [];
  bool _loading = true;
  String? _error;
  int _generation = 0;

  /// Owned above the shell branch so switching the presentation style moves
  /// the same content element (and expanded cards/scroll) between the classic
  /// AppBar shell and the archive header.
  final _contentKey = GlobalKey(debugLabel: 'cached-dramas-content');
  final _anchor = CacheListAnchor(debugLabel: 'cached-dramas');
  bool? _layoutClassic;
  bool? _appliedClassic;

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_reload);
    _downloader.addListener(_onTasksChanged);
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final classic = AppUiScope.isClassic(context);
    final previous = _layoutClassic;
    _layoutClassic = classic;
    if (previous == null || previous == classic) return;
    // The classic/archive lists use different episode-card heights. Capture
    // the first visible stable row before the shell rebuild swaps the list;
    // the post-frame restore runs after the new maxScrollExtent is known.
    final content = _contentKey.currentContext;
    if (content != null) {
      _anchor.capture(content, _anchorIds(_downloader.value));
    }
    _restoreAnchorAfterLayout();
  }

  /// The scope notifies before the page rebuilds, so the first post-frame
  /// callback can still see the old list. Wait until this page has actually
  /// built the target style, then restore into the new ScrollPosition.
  void _restoreAnchorAfterLayout() {
    final target = _layoutClassic;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _layoutClassic != target) return;
      if (_appliedClassic != target) {
        _restoreAnchorAfterLayout();
        return;
      }
      final content = _contentKey.currentContext;
      if (content != null) _anchor.restore(content);
    });
  }

  @override
  void dispose() {
    _store.changes.removeListener(_reload);
    _anchor.dispose();
    _downloader.removeListener(_onTasksChanged);
    super.dispose();
  }

  void _onTasksChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    try {
      final dramas = await _store.dramas();
      if (!mounted || generation != _generation) return;
      setState(() {
        _dramas = dramas;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = '无法读取缓存';
        });
      }
    }
  }

  Future<bool> _confirm(String title, String content) =>
      showSettingsConfirmDialog(
        context: context,
        title: title,
        message: content,
        confirmLabel: '删除',
        destructive: true,
      );

  Future<void> _deleteDrama(CachedDramaSummary summary) async {
    if (!await _confirm(
      '删除《${summary.drama.title}》的缓存',
      '已下载的 ${summary.episodes.length} 集会从设备删除，联网后可重新缓存。',
    )) {
      return;
    }
    await _store.removeDrama(summary.drama.id);
  }

  Future<void> _deleteEpisode(CachedEpisode episode) async {
    if (!await _confirm('删除这一集', '联网后可重新缓存。')) return;
    await _store.removeEpisode(episode.itemId);
  }

  Future<void> _clearAll() async {
    if (!await _confirm('清空全部离线缓存', '所有已下载的剧集会从设备删除，联网后可重新缓存。')) {
      return;
    }
    for (final summary in _dramas) {
      await _store.removeDrama(summary.drama.id);
    }
  }

  Future<void> _openActions(BuildContext anchor) async {
    final action = await showGlassMenu<_CacheAction>(
      context: anchor,
      reduceMotion: MediaQuery.disableAnimationsOf(anchor),
      builder: (menu) => ListenableBuilder(
        listenable: _downloader,
        builder: (context, _) {
          final tasks = _downloader.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlassMenuItem(
                key: const ValueKey('dramas-pause-all'),
                icon: CupertinoIcons.pause_circle,
                label: '暂停全部下载',
                enabled: tasks.any(
                  (task) =>
                      task.status == DramaDownloadStatus.downloading ||
                      task.status == DramaDownloadStatus.waiting,
                ),
                onPressed: () => Navigator.pop(menu, _CacheAction.pause),
              ),
              GlassMenuItem(
                key: const ValueKey('dramas-resume-all'),
                icon: CupertinoIcons.play_circle,
                label: '继续全部下载',
                order: 1,
                enabled: tasks.any(
                  (task) => task.status == DramaDownloadStatus.paused,
                ),
                onPressed: () => Navigator.pop(menu, _CacheAction.resume),
              ),
              GlassMenuItem(
                key: const ValueKey('dramas-clear-all'),
                icon: CupertinoIcons.trash,
                label: '清空全部缓存',
                order: 2,
                enabled: _dramas.isNotEmpty,
                onPressed: () => Navigator.pop(menu, _CacheAction.clear),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _CacheAction.pause:
        _downloader.pauseAll();
      case _CacheAction.resume:
        _downloader.resumeAll();
      case _CacheAction.clear:
        await _clearAll();
      case null:
        break;
    }
  }

  /// 尚未落成 [CachedEpisode]、仍属于本剧的在途任务。
  List<DramaDownloadTask> _pendingTasks(CachedDramaSummary summary) => [
    for (final task in _downloader.tasksFor(summary.drama.id))
      if (!summary.episodes.any((episode) => episode.itemId == task.itemId))
        task,
  ];

  /// 未归入任何剧集卡片的任务（目录尚未落盘）。
  Iterable<DramaDownloadTask> _looseTasks(List<DramaDownloadTask> tasks) sync* {
    for (final task in tasks) {
      final covered = _dramas.any(
        (summary) =>
            summary.drama.id == task.seriesId &&
            summary.episodes.any((episode) => episode.itemId == task.itemId),
      );
      if (!covered) yield task;
    }
  }

  /// The list padding follows the discrete style, not the animated theme
  /// tokens: a style switch must settle the new indent in the same frame as
  /// the list, or the post-frame anchor restore would land 8dp off once
  /// `featurePadding` finishes animating between 20 and 12.
  EdgeInsets _listPadding(BuildContext context) {
    final classic = AppUiScope.isClassic(context);
    final tokens = AppUiScope.presentationOf(context).tokens;
    final media = MediaQuery.of(context);
    return EdgeInsets.fromLTRB(
      tokens.pageGutter,
      media.padding.top + FrostedHeader.toolbarHeight + (classic ? 12 : 20),
      tokens.pageGutter,
      media.padding.bottom + 32,
    );
  }

  /// Stable row order shared by the anchor capture and both list builders:
  /// 目录未落盘的 loose 任务在前，按剧聚合的卡片在后。
  Iterable<String> _anchorIds(List<DramaDownloadTask> tasks) sync* {
    for (final task in _looseTasks(tasks)) {
      yield 'task:${task.itemId}';
    }
    for (final item in _dramas) {
      yield 'drama:${item.drama.id}';
    }
  }

  Widget _anchoredTask(DramaDownloadTask task, Widget child) => KeyedSubtree(
    key: _anchor.itemKey('task:${task.itemId}', title: task.title),
    child: KeyedSubtree(
      key: ValueKey('cached-drama-task-${task.itemId}'),
      child: child,
    ),
  );

  Widget _anchoredDrama(CachedDramaSummary item, Widget child) => KeyedSubtree(
    key: _anchor.itemKey('drama:${item.drama.id}', title: item.drama.title),
    child: KeyedSubtree(
      key: ValueKey('cached-drama-row-${item.drama.id}'),
      child: child,
    ),
  );

  Widget _body(
    List<DramaDownloadTask> tasks,
    ColorScheme scheme, {
    required bool classic,
  }) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final supportsPlayback = supportsVideoPlayback;
    final emptyMessage = supportsPlayback
        ? '播放页「更多 → 离线缓存」选择想下载的集；下载的内容不会被自动清理。'
        : '当前平台暂不支持视频播放，可在此查看和删除已有缓存；缓存不会被自动清理。';
    if (classic) {
      if (_error case final error?) {
        return CacheErrorState(message: error, onRetry: _reload);
     t, constraints) {
                    final columns = _chipColumnsFor(
                      constraints.maxWidth - categoryDimRailWidth - 32,
                    );
                    _columns = columns;
                    return Row(
                      children: [
                        CategoryDimRail(
                          titles: [
                            for (final section in _sections) section.title,
                          ],
                          selectedIndex: _selected,
                          onSelect: _scrollToSection,
                        ),
                        Expanded(
                          child: _SectionList(
                            state: this,
                            columns: columns,
                            onSearch: (name) => _openSearch(tag: name),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 顶栏：返回 + 横向频道 tab + 搜索。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.onSearch,
  });

  final List<CategoryTab> tabs;
  final int selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final inDesktopFrame =
        isWindowsDesktop && DesktopShellScope.hasFrameOf(context);
    return Container(
      height: 48,
      decoration: isWindowsDesktop
          ? BoxDecoration(
              color: palette.canvas,
              border: Border(bottom: BorderSide(color: palette.line)),
            )
          : null,
      child: Row(
        children: [
          // 桌面壳层顶栏已经有「← 什锦铺」，这里再放一个返回键就是两个
          // 箭头上下叠着。手机上保留官方形态。
          if (isWindowsDesktop)
            const SizedBox(width: 16)
          else
            IconButton(
              key: const Key('category_back'),
              icon: Icon(
                LucideIcons.chevron_left,
                size: 24,
                color: palette.ink,
              ),
              onPressed: () => Navigator.maybePop(context),
            ),
          Expanded(
            child: tabs.isEmpty
                ? const SizedBox.shrink()
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 8),
                    itemCount: tabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 24),
                    itemBuilder: (context, index) {
                      final tab = tabs[index];
                      final isSelected = int.tryParse(tab.value) == selected;
                      return GestureDetector(
                        key: ValueKey('category_tab_${tab.value}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelect(tab.value),
                        child: Center(
                          child: Text(
                            tab.name,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: isSelected
                                  ? palette.ink
                                  : (palette.eink
                                        ? palette.ink
                                        : palette.custom != null
                                        ? palette.muted
                                        : const Color(0xFF8C8C8C)),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (!inDesktopFrame)
            IconButton(
              key: const Key('category_search'),
              icon: Icon(LucideIcons.search, size: 20, color: palette.ink),
              tooltip: '搜索',
              onPressed: onSearch,
            ),
        ],
      ),
    );
  }
}

/// 右侧内容区：官方是 12dp 圆角画布 + `contentPadding(横16, 底16)` 的
/// LazyColumn，每组「组头 + chunked(3) 网格行」两个 item；此处一组一个
/// item（组头 + Column(网格行)），行高全是定值，滚动定位用前缀和。
class _SectionList extends StatelessWidget {
  const _SectionList({
    required this.state,
    required this.columns,
    required this.onSearch,
  });

  final _CategoryPageState state;
  final int columns;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final sectionRadius = palette.custom != null
        ? HomePalette.panelRadiusOf(context)
        : palette.isArchive
        ? 4.0
        : 12.0;
    return Container(
      decoration: BoxDecoration(
        color: palette.canvas,
        borderRadius: BorderRadius.horizontal(
          left: Radius.circular(sectionRadius),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.builder(
        key: const ValueKey('category_tile_list'),
        controller: state._scroll,
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: state._sections.length,
        itemBuilder: (context, index) => _SectionView(
          state: state,
          index: index,
          section: state._sections[index],
          columns: columns,
          onSearch: onSearch,
        ),
      ),
    );
  }
}

class _SectionView extends StatelessWidget {
  const _SectionView({
    required this.state,
    required this.index,
    required this.section,
    required this.columns,
    required this.onSearch,
  });

  final _CategoryPageState state;
  final int index;
  final _Section section;
  final int columns;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final collapsible = section.tiles.length > _collapsedCount;
    final visible = collapsible && !state._expanded.contains(index)
        ? section.tiles.take(_collapsedCount).toList()
        : section.tiles;

    return Column(
      children: [
        _SectionHeader(
          keyIndex: index,
          title: section.title,
          collapsible: collapsible,
          expanded: state._expanded.contains(index),
          onToggle: () => state._toggle(index),
        ),
        for (var i = 0; i < visible.length; i += columns)
          _ChipRow(
            tiles: visible.sublist(i, (i + columns).clamp(0, visible.length)),
            columns: columns,
            onSearch: onSearch,
          ),
      ],
    );
  }
}

/// 组头行：上距 16、行高 24；左端组名（12sp 灰），>30 的组右端挂
/// 「展开/收起」（12sp + 12dp 箭头，官方 `CategoryLayoutKt` 766-786）。
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.keyIndex,
    required this.title,
    required this.collapsible,
    required this.expanded,
    required this.onToggle,
  });

  final int keyIndex;
  final String title;
  final bool collapsible;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final gray = palette.dark || palette.eink || palette.custom != null
        ? palette.muted
        : const Color(0xFF969696);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SizedBox(
        height: 24,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: TextStyle(fontSize: 12, color: gray)),
            if (collapsible)
              GestureDetector(
                key: ValueKey('category_expand_toggle_$keyIndex'),
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
                child: Row(
                  children: [
                    Text(
                      expanded ? '收起' : '展开',
                      style: TextStyle(fontSize: 12, color: gray),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      expanded
                          ? LucideIcons.chevron_up
                          : LucideIcons.chevron_down,
                      size: 12,
                      color: gray,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 一行 [columns] 颗等宽 chip（官方 `chunked(3)` + 每颗 `weight(1f)`，手机上
/// 就是三列；桌面按宽度加列）。不足 [columns] 颗的尾行用同权 Spacer 补位，
/// 保持前几颗不抢宽。列距 7dp。
class _ChipRow extends StatelessWidget {
  const _ChipRow({
    required this.tiles,
    required this.columns,
    required this.onSearch,
  });

  final List<CategoryTile> tiles;
  final int columns;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final cells = <Widget>[];
    for (var i = 0; i < columns; i++) {
      if (i > 0) cells.add(const SizedBox(width: 7));
      cells.add(
        Expanded(
          child: i < tiles.length
              ? _CategoryChip(
                  tile: tiles[i],
                  onTap: () => onSearch(tiles[i].name),
                )
              : const SizedBox(),
        ),
      );
    }
    return Row(children: cells);
  }
}

/// 一颗分类 chip：定宽（由 `_ChipRow` 的 Expanded 决定）、定高 30dp、
/// 圆角 6dp、底 #ECECEC、上下边距 6/4；内容水平居中，热门项左侧 16dp
/// 近黑火苗（真机像素取证：官方火苗非橙，与文字同色系）。
class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.tile, required this.onTap});

  final CategoryTile tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final chipRadius = palette.isMinimal
        ? 8.0
        : palette.isArchive
        ? 4.0
        : 6.0;
    final useCardChip =
        palette.custom != null || palette.isMinimal || palette.isArchive;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: HomePressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(chipRadius),
        semanticLabel: '搜索${tile.name}分类',
        child: Container(
          key: ValueKey('category_tile_${tile.id}_${tile.name}'),
          height: 30,
          decoration: BoxDecoration(
            color: palette.eink
                ? Colors.white
                : useCardChip
                ? palette.surface
                : (palette.dark ? palette.soft : const Color(0xFFECECEC)),
            borderRadius: BorderRadius.circular(chipRadius),
            border: palette.eink
                ? Border.all(color: palette.line)
                : useCardChip
                ? Border.all(color: palette.line, width: 0.6)
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (tile.hot) ...[
                Icon(LucideIcons.flame, size: 16, color: palette.ink),
                const SizedBox(width: 2),
              ],
              Text(
                tile.name,
                style: TextStyle(fontSize: 14, color: palette.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
