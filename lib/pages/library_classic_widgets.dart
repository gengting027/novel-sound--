import '../services/drama_feature_preferences.dart';
import '../widgets/tablet_layout.dart';
import '../widgets/theme_backdrop.dart';

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../services/sync/multi_device_sync_service.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../models/shelf_categories.dart';
import '../models/shelf_identity.dart';
import '../models/shelf_view_state.dart';
import '../models/shuqi_book.dart';
import '../services/app_log.dart';
import '../services/app_style_tokens.dart';
import '../services/app_theme.dart';
import '../services/theme_package.dart';
import '../services/book_open_preferences.dart';
import '../services/book_epub_export.dart';
import '../services/book_updates.dart';
import '../services/chapter_cache_store.dart';
import '../services/cached_library.dart';
import '../services/shell_visibility.dart';
import '../services/classic_shelf_layout.dart';
import '../services/connectivity_status.dart';
import '../services/desktop_platform.dart';
import '../services/imported_book_store.dart';
import '../services/last_read_launcher.dart';
import '../services/legado_reader_bridge.dart';
import '../services/legado_source_store.dart';
import '../services/platform_capabilities.dart';
import '../services/haptic_preferences.dart';
import '../services/library_store.dart';
import '../services/media_history_store.dart';
import '../services/plugin_manager.dart';
import '../services/rss_reader_bridge.dart';
import '../services/shelf_group_store.dart';
import '../services/shelf_projection.dart';
import '../services/shelf_store.dart';
import '../services/shelf_view_store.dart';
import '../services/txt_text_pipeline.dart';
import '../services/update_check_gate.dart';
import '../widgets/bookshelf_card.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/home/home_chip.dart';
import '../widgets/home/home_design.dart';
import '../widgets/root_back_coordinator.dart';
import '../widgets/shelf/book_collection_tiles.dart';
import '../widgets/shelf/shelf_book_edit_sheet.dart';
import '../widgets/shelf/shelf_collection_view.dart';
import '../widgets/shelf/shelf_design.dart';
import '../widgets/shelf/shelf_empty.dart';
import '../widgets/shelf/shelf_group_strip.dart';
import '../widgets/shelf/shelf_groups_sheet.dart';
import '../widgets/shelf/shelf_kind_filter.dart';
import '../widgets/shelf/shelf_performance_scope.dart';
import '../widgets/shelf/shelf_search_bar.dart';
import '../widgets/tab_swipe_area.dart';
import '../widgets/sliding__updateShelfSearch(String query) {
    if (_shelfSearchQuery == query) return;
    setState(() => _shelfSearchQuery = query);
  }

  void _clearShelfSearch() {
    _shelfSearchController.clear();
    setState(() => _shelfSearchQuery = '');
  }

  Future<void> _selectCategory(String category) async {
    await _persist(
      () => ShelfViewStore.instance.setCategoryOf(_scope, category),
      message: '分类已更新，但未能保存',
    );
  }

  bool get _hasShelfSearch => _shelfSearchQuery.trim().isNotEmpty;

  String? _groupNameForKey(String contentKey) {
    final store = ShelfGroupStore.instance;
    if (!store.isReady) return null;
    final group = store.groupOfKey(contentKey);
    if (group == ShelfCategory.unfiled) return null;
    return store.nameOf(group);
  }

  bool get _allSelectedPinned {
    final selected = _selectedShelfEntries;
    return selected.isNotEmpty && selected.every((entry) => entry.pinned);
  }

  List<_ShelfEntry> get _selectedShelfEntries {
    final source = _tab == 2 ? _collection : _shelf;
    return [
      for (final entry in source)
        if (_selected.contains(entry.selectionKey)) entry,
    ];
  }

  Future<void> _togglePinSelected() async {
    final selected = _selectedShelfEntries;
    if (selected.isEmpty) return;
    final pin = !selected.every((entry) => entry.pinned);
    final keys = [for (final entry in selected) ShelfStore.keyOf(entry.item)];
    try {
      await ShelfStore.instance.setPinnedKeys(keys, pinned: pin);
      if (!mounted) return;
      _exitEdit();
      _showSnack(
        pin ? '已置顶 ${selected.length} 本' : '已取消置顶 ${selected.length} 本',
      );
    } catch (_) {
      if (mounted) _showSnack('更新置顶状态失败，请重试');
    }
  }

  Future<void> _togglePinSingle(_ShelfEntry entry) async {
    try {
      final pinned = await ShelfStore.instance.togglePin(entry.item);
      if (mounted) {
        _showSnack(pinned ? '已置顶《${entry.title}》' : '已取消置顶《${entry.title}》');
      }
    } catch (_) {
      if (mounted) _showSnack('更新置顶状态失败，请重试');
    }
  }

  Future<void> _editSelectedBookInfo() async {
    final selected = _selectedShelfEntries;
    if (selected.length != 1) return;
    final target = selected.single;
    _exitEdit();
    await _editBookInfo(target);
  }

  Future<void> _editBookInfo(_ShelfEntry entry) async {
    final record =
        ShelfStore.instance.recordOf(entry.item) ?? entry.toShelfRecord();
    try {
      final saved = await showShelfBookEditSheet(context, record: record);
      if (saved && mounted) {
        _load();
        _showSnack('已保存书籍信息');
      }
    } catch (error) {
      if (mounted) {
        _showSnack(error is FormatException ? error.message : '保存失败，请重试');
      }
    }
  }

  Future<void> _openBookQuickActions(_ShelfEntry entry) async {
    if (_editing || _tab == 1) return;
    final groupName = _groupNameForKey(entry.contentKey);
    final action = await showShelfBookQuickActions(
      context,
      item: entry.item,
      pinned: entry.pinned,
      groupName: groupName,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case ShelfQuickAction.pinToggle:
        await _togglePinSingle(entry);
      case ShelfQuickAction.editInfo:
        await _editBookInfo(entry);
      case ShelfQuickAction.moveCategory:
        await _moveSingleToCategory(entry);
      case ShelfQuickAction.exportEpub:
        await _exportImportedBookEpub(entry.item.id);
      case ShelfQuickAction.remove:
        await _removeSingleFromShelf(entry);
    }
  }

  Future<void> _exportImportedBookEpub(String bookId) async {
    if (_exportingImportedEpub || !ImportedBookStore.isLocalBookId(bookId)) {
      return;
    }
    _exportingImportedEpub = true;
    _showSnack('正在从本地章节生成 EPUB…');
    final exporter = BookEpubExport(sink: const PlatformEpubSink());
    try {
      final source = await loadImportedBookEpubSource(
        ImportedBookStore.instance,
        bookId,
      );
      if (source == null) {
        _showSnack('导出失败：找不到可用的本地 TXT / EPUB 章节');
        return;
      }
      await exporter.start(
        bookId: source.book.id,
        title: source.book.title,
        author: source.book.author,
        directoryLoader: (_) async => source.chapters,
        chapterLoader: (chapter) async =>
            source.chapterBodies[chapter.itemId] ??
            (throw StateError('本地章节正文不可用')),
        sourceResources: source.resources,
        coverBytes: source.coverBytes,
        coverExtension: source.coverExtension,
      );
      final message = exporter.value.message;
      if (message != null) _showSnack(message);
    } catch (_) {
      _showSnack('导出失败：本地书籍读取失败，未写入文件');
    } finally {
      exporter.dispose();
      _exportingImportedEpub = false;
    }
  }

  Future<void> _moveSingleToCategory(_ShelfEntry entry) async {
    final store = ShelfGroupStore.instance;
    if (!store.isReady) {
      _showSnack('分类暂不可用，请稍后再试');
      return;
    }
    final category = await chooseShelfCategory(
      context,
      store: store,
      selected: store.groupOfKey(entry.contentKey),
      reduceMotion: _reduceMotion,
    );
    if (!mounted || category == null) return;
    try {
      await store.assignKeys([entry.contentKey], category);
      if (mounted) _showSnack('已移至「${store.nameOf(category)}」');
    } catch (error) {
      if (mounted) {
        _showSnack(error is FormatException ? error.message : '移动分类失败，请重试');
      }
    }
  }

  Future<void> _removeSingleFromShelf(_ShelfEntry entry) async {
    setState(() {
      _selected
        ..clear()
        ..add(entry.selectionKey);
    });
    await _removeFromShelf();
  }

  Widget _buildShelfGroupStrip(int tab) {
    final store = ShelfGroupStore.instance;
    if (tab != 0 ||
        _editing ||
        !store.isReady ||
        (store.groups.isEmpty && _shelf.isEmpty)) {
      return const SizedBox.shrink();
    }
    final counts = <String, int>{};
    var unfiledCount = 0;
    for (final entry in _shelf) {
      if (!DramaFeaturePreferences.allowsKind(entry.item.kind)) continue;
      final group = store.groupOfKey(entry.contentKey);
      if (group == ShelfCategory.unfiled) {
        unfiledCount++;
      } else {
        counts[group] = (counts[group] ?? 0) + 1;
      }
    }
    final total = _shelf
        .where((e) => DramaFeaturePreferences.allowsKind(e.item.kind))
        .length;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ShelfGroupStrip(
        selected: _categoryForTab(tab),
        groups: store.groups,
        counts: counts,
        totalCount: total,
        unfiledCount: unfiledCount,
        onSelect: _selectCategory,
        onManage: _openCategorySheet,
      ),
    );
  }

  Widget _buildShelfSearchBar(int tab) {
    if (_editing || tab == 1) return const SizedBox.shrink();
    return ShelfSearchBar(
      visible: _shelfSearchOpen,
      controller: _shelfSearchController,
      focusNode: _shelfSearchFocusNode,
      onChanged: _updateShelfSearch,
      onClear: _clearShelfSearch,
      onClose: _toggleShelfSearch,
    );
  }

  Widget? _itemActionButton(_ShelfEntry entry) {
    if (_editing || _tab == 1) return null;
    final palette = HomePalette.of(context);
    return IconButton(
      key: Key('shelf-item-actions-${entry.contentKey}'),
      tooltip: '书籍操作',
      onPressed: () => unawaited(_openBookQuickActions(entry)),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      padding: EdgeInsets.zero,
      icon: Icon(Icons.more_vert, size: 18, color: palette.muted),
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _persist(
    Future<void> Function() action, {
    String message = '设置已更新，但未能保存',
  }) async {
    try {
      await action();
    } catch (_) {
      _showSnack(message);
    }
  }

  Future<void> _openViewSheet({
    ShelfViewTarget target = ShelfViewTarget.all,
  }) async {
    final view = ShelfViewStore.instance;
    await showJellySheet<void>(
      context: context,
      reduceMotion: _reduceMotion,
      heightFactor: .86,
      builder: (sheet) => ListenableBuilder(
        listenable: view,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: ShelfViewOptions(
            target: target,
            mode: view.mode,
            onModeChanged: (mode) =>
                _persist(() => view.setMode(mode), message: '布局已更新，但未能保存'),
            density: view.state.density,
            onDensityChanged: (density) =>
                _persist(() => view.setGridDensity(density)),
            preferences: view.shelfPreferences,
            onPreferencesChanged: (preferences) =>
                _persist(() => view.setShelfPreferences(preferences)),
            gridViewport: _gridViewport,
            onShowLayoutOptions: target == ShelfViewTarget.collection
                ? () {
                    Navigator.pop(sheet);
                    unawaited(_openViewSheet());
                  }
                : null,
          ),
        ),
      ),
    );
  }

  Future<void> _openFilterSheet() async {
    final view = ShelfViewStore.instance;
    await showJellySheet<void>(
      context: context,
      reduceMotion: _reduceMotion,
      heightFactor: .82,
      builder: (sheet) => ListenableBuilder(
        listenable: view,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: ShelfFilterOptions(
            sort: view.state.sort,
            reading: view.state.filter,
            source: view.state.source,
            cachedAvailable: _cacheScanComplete,
            onSort: (value) => _persist(() => view.setSort(value)),
            onReading: (value) => _persist(() => view.setFilter(value)),
            onSource: (value) => _persist(() => view.setSource(value)),
          ),
        ),
      ),
    );
  }

  Future<void> _openCategorySheet() async {
    final store = ShelfGroupStore.instance;
    final scope = _scope;
    final items = [for (final entry in _entriesForScope(scope)) entry.item];
    final result = await showShelfGroupsSheet(
      context,
      store: store,
      selected: _categoryForSheet,
      reduceMotion: _reduceMotion,
      items: items,
    );
    if (!mounted || result == null || !store.isReady) return;
    await _persist(
      () => ShelfViewStore.instance.setCategoryOf(scope, result),
      message: '分类已更新，但未能保存',
    );
  }

  Future<void> _clearFilters() async {
    final view = ShelfViewStore.instance;
    await _persist(() => view.setSort(ShelfSort.recentRead));
    await _persist(() => view.setFilter(ShelfReadingFilter.all));
    await _persist(() => view.setSource(ShelfSourceFilter.all));
    await _persist(() => view.setCategoryOf(_scope, ShelfCategory.all));
    if (mounted && _tab == 2) setState(() => _collectionFilter = null);
    if (mounted && _tab == 0 && _shelfKindFilter != null) {
      setState(() => _shelfKindFilter = null);
    }
    if (mounted && (_shelfSearchQuery.isNotEmpty || _shelfSearchOpen)) {
      _shelfSearchController.clear();
      setState(() {
        _shelfSearchQuery = '';
        _shelfSearchOpen = false;
      });
    }
  }

  Future<void> _openMoreMenu(BuildContext anchor) async {
    final action = await showGlassMenu<_MenuAction>(
      context; the
    // notice's own center by P/2 − 0.1P = 0.4P (the 0.1 factor comes from
    // the -0.2 alignment scaling with block height), so 0.4P = 0.6 ×
    // headerHeight → P = 1.5 × headerHeight restores the exact same
    // on-screen center as the views without dynamic rows.
    return Align(
      alignment: const Alignment(0, -0.2),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          sectionPadding,
          sectionPadding,
          sectionPadding,
          sectionPadding + 1.5 * headerHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(iconPadding),
              decoration: BoxDecoration(
                color: palette.soft,
                borderRadius: BorderRadius.circular(ShelfTokens.radiusCard),
              ),
              child: Icon(
                icon,
                size: iconSize,
                color: palette.eink
                    ? Colors.black
                    : palette.muted.withValues(alpha: .65),
              ),
            ),
            SizedBox(height: titleGap),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: palette.ink,
              ),
            ),
            if (message != null) ...[
              SizedBox(height: messageGap),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
            ],
            if (actionLabel != null) ...[
              SizedBox(height: actionGap),
              FilledButton(
                key: actionKey,
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.eink
                      ? palette.ink
                      : HomePalette.accentOf(context),
                  foregroundColor: palette.eink ? palette.canvas : Colors.white,
                  padding: EdgeInsets.symmetric(
                    horizontal: largeText ? 20 : 24,
                    vertical: largeText ? 8 : 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                child: Text(actionLabel!),
              ),
            ],
            if (onCachedBooks != null) ...[
              SizedBox(height: cachedBooksGap),
              TextButton.icon(
                key: const Key('shelf-cached-books-button'),
                onPressed: onCachedBooks,
                style: TextButton.styleFrom(foregroundColor: palette.muted),
                icon: const Icon(LucideIcons.download, size: 16),
                label: const Text('查看已缓存'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ClassicBottomAction extends StatelessWidget {
  const _ClassicBottomAction({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = onTap == null ? color.withValues(alpha: .35) : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ShelfTokens.radiusButton),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 24, color: foreground),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
