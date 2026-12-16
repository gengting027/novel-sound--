// Mobile settings use the same restrained shell in both presentations.
// Windows retains its embedded archive/classic layout and all actions share
// the existing handlers.
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_build_info.dart';
import '../services/desktop_platform.dart' show isWindowsDesktop;
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/classic_settings_icons.dart';
import '../widgets/settings/settings_adaptive.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_presentation.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/wenku/wenku_ui.dart';

/// About page in the selected presentation: centered logo/name header, a short
/// intro paragraph, then the version / updates / licences / source / feedback
/// rows and the support card.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  static const versionText = AppBuildInfo.version;

  /// Bundled WeChat reward code (赞赏码), shown large in a dialog from the
  /// support card. Copied from .github/wechat.png, the same image the repo's
  /// FUNDING.yml points at.
  static const _wechatRewardAsset = 'assets/images/wechat_reward.png';

  /// Pixel width of the bundled logo (assets/images/app_logo.webp). The logo
  /// is displayed at 80dp, so it only needs re-decoding above 4× DPI; clamping
  /// to the asset's real width keeps a high-DPI device from asking the decoder
  /// to upscale a surface the asset does not have. Keep it in sync with
  /// LOGO_SIZE in scripts/generate_app_icons.py.
  static const _logoPixelWidth = 384;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = HomePalette.of(context);
    final scheme = theme.colorScheme;
    final classic = AppUiScope.isClassic(context);
    final mobile = !isWindowsDesktop;

    final content = ListView(
      key: const ValueKey('about-scroll'),
      padding: mobile
          ? EdgeInsets.fromLTRB(
              16 + MediaQuery.paddingOf(context).left,
              12,
              16 + MediaQuery.paddingOf(context).right,
              24 + MediaQuery.paddingOf(context).bottom,
            )
          : featurePadding(context),
      children: [
        const _AboutLogo(),
        const SizedBox(height: 12),
        const _AboutHeading(),
        const SizedBox(height: 16),
        Text(
          '什锦铺把小说、短剧、漫剧、漫画和听书聚到一起。'
          '所有签名与解密都在你的手机本地完成，不依赖第三方服务。',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: mobile ? palette.muted : scheme.onSurfaceVariant,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 12),
        // The archive page labels its info panel; the pre-#291 page put the
        // grouped card straight under the intro paragraph.
        if (!mobile && !classic) ...[
          const SizedBox(height: 12),
          const SettingsSection(title: '应用信息', code: 'FQAPP / ABOUT'),
          const SizedBox(height: 14),
        ],
        const _AboutInfoCard(),
        const SizedBox(height: 20),
        const _SupportCard(),
        const SizedBox(height: 24),
        Center(
          child: Text(
            '仅限个人学习研究使用\n请遵守相关法律法规',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: palette.muted, height: 1.5),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
    if (mobile) {
      final page = SettingsPresentation(
        child: SettingsScaffold(
          title: '关于',
          showBack: Navigator.of(context).canPop(),
          body: content,
        ),
      );
      return classic ? page : WenkuScope(entrance: false, child: page);
    }
    return SettingsArchivePage(
      title: '关于',
      code: 'SYSTEM / ABOUT',
      child: content,
    );
  }

  /// 版本行点按：把版本号写进剪贴板，并用 SnackBar 明示已复制。
  static void _copyVersion(BuildContext context) {
    unawaited(Clipboard.setData(ClipboardData(text: AppBuildInfo.label)));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制版本号')));
  }

  /// 微信赞赏码弹窗：大图 + 一句扫码提示，点遮罩或「关闭」退出。
  static Future<void> _showWechatReward(BuildContext context) {
    final palette = HomePalette.of(context);
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  _wechatRewardAsset,
                  width: 240,
                  height: 240,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '微信扫一扫，赞赏作者',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 信息卡：版本（点按复制）、检查更新、开源许可、源码与反馈。
class _AboutInfoCard extends StatelessWidget {
  const _AboutInfoCard();

  /// Fixed chrome around the version row: card gutters, the 38dp icon tile (or
  /// the 21dp archive glyph), the gaps and the trailing copy glyph/chevron.
  static const _classicChrome = 16 + 16 + 38 + 12 + 12 + 6 + 15;
  static const _archiveChrome = 16 + 16 + 21 + 12 + 8 + 8 + 14 + 6 + 15;

  static double _textWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final classic = AppUiScope.isClassic(context);
    final scheme = Theme.of(context).colorScheme;
    final palette = HomePalette.of(context);
    final versionStyle = const TextStyle(fontSize: 13);
    final titleStyle = const TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
    );
    final muted = classic ? palette.muted : scheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep the version inline while it and the row title fit; otherwise
        // move it to the subtitle so 320dp / 2× text cannot overflow the row
        // (the trailing row has natural width and cannot shrink).
        final mobile = !isWindowsDesktop;
        final chrome = mobile
            ? 16 + 16 + (classic ? 40 : 20) + 12 + 12 + 8 + 16
            : (classic ? _classicChrome : _archiveChrome);
        final needed =
            chrome +
            _textWidth(context, '当前版本', titleStyle) +
            _textWidth(context, AppBuildInfo.label, versionStyle);
        final inline = constraints.maxWidth >= needed;
        final copyIcon = Icon(
          LucideIcons.copy,
          size: mobile ? 16 : 15,
          color: classic ? palette.muted : scheme.onSurfaceVariant,
        );
        final rows = <Widget>[
          _InfoRow(
            icon: LucideIcons.badge_check,
            title: '当前版本',
            subtitle: inline ? null : AppBuildInfo.label,
            trailing: inline
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppBuildInfo.label,
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                      SizedBox(width: mobile ? 8 : 6),
                      copyIcon,
                    ],
                  )
                : copyIcon,
            onTap: () => AboutPage._copyVersion(context),
          ),
          _InfoRow(
            icon: LucideIcons.square_arrow_out_up_right,
            title: '检查更新',
            subtitle: '前往 GitHub 发布页查看新版本',
            onTap: () => _launchExternalUrl(
              context,
              'https://github.com/ch6vip/novel-sound/releases',
            ),
          ),
          _InfoRow(
            icon: LucideIcons.scale,
            title: '开源许可',
            subtitle: 'GPL-3.0 与第三方组件许可',
            onTap: () => showLicensePage(
              context: context,
              applicationName: '什锦铺',
              applicationVersion: AboutPage.versionText,
              applicationLegalese:
                  '什锦铺基于 GPL-3.0 协议开源，第三方组件遵循其各自的许可协议。'
                  'Wenku8 Flutter 界面来源与许可文本见 assets/licenses/wenku8。',
            ),
          ),
          _InfoRow(
            icon: LucideIcons.code_xml,
            title: '源代码',
            subtitle: 'github.com/ch6vip/novel-sound',
            onTap: () => _launchExternalUrl(
              context,
              'https://github.com/ch6vip/novel-sound',
            ),
          ),
          _InfoRow(
            icon: LucideIcons.message_square,
            title: '问题反馈',
            subtitle: '前往 GitHub Issues 提交',
            onTap: () => _launchExternalUrl(
              context,
              'https://github.com/ch6vip/novel-sound/issues',
            ),
          ),
        ];
        if (classic) return SettingsGroupCard(children: rows);
        if (mobile) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < rows.length; index++) ...[
                if (index > 0)
                  Divider(height: 0, thickness: 0, color: palette.line),
                rows[index],
              ],
            ],
          );
        }
        return ContentPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        );
      },
    );
  }
}

/// Information row: leading icon, title/subtitle and an optional trailing
/// value. The whole row is the tap target.
///
/// Classic renders the pre-#291 `SettingsRow` (soft icon tile, 38dp square);
/// archive keeps the Wenku8 inline row.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final classic = AppUiScope.isClassic(context);
    if (classic ||#ell.
      final book = _firstBook(cell);
      if (book != null) {
        addBook(book);
      } else {
        // Drama-board entries arrive in video-shaped cells the book path
        // cannot read; the feed's parser knows their field conventions.
        final video = _firstVideo(cell);
        if (video != null) addVideo(video);
      }
      final nested = cell['cell_data'];
      if (nested is! List) continue;
      for (final sub in nested) {
        if (sub is! Map) continue;
        final subBook = _firstBook(sub);
        if (subBook != null) {
          addBook(subBook);
        } else {
          final subVideo = _firstVideo(sub);
          if (subVideo != null) addVideo(subVideo);
        }
      }
    }
    return RankBoard(
      entries: List.unmodifiable(entries),
      hasMore: data['has_more'] == true,
    );
  }

  /// Rank cells wrap the work in `book_data` (a list), sometimes with the book
  /// fields inline instead.
  static Map<String, dynamic>? _firstBook(Map<dynamic, dynamic> cell) {
    final raw = cell['book_data'];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) return Map<String, dynamic>.from(entry);
      }
    } else if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    if (cell['book_name'] != null) return Map<String, dynamic>.from(cell);
    return null;
  }

  static RankEntry? _entry(Map<String, dynamic> book, int position) {
    final id = _string(book['book_id']);
    final title = _string(book['book_name']);
    if (id.isEmpty && title.isEmpty) return null;
    final category = _string(book['category']);
    return RankEntry(
      position: position,
      id: id,
      title: title,
      cover: _string(book['thumb_url']),
      author: _string(book['author']),
      abstract: _string(book['abstract']),
      category: category.isEmpty
          ? ''
          : category.split(RegExp('[,，]')).first.trim(),
      creationStatus: _int(book['creation_status'], fallback: -1),
      wordNumber: _int(book['word_number']),
      readCount: _string(book['read_count']),
      tags: parseRankTags(book['secondary_info_list']),
    );
  }

  /// A drama-board cell: it carries `video_data`, or the series identifiers
  /// inline. Book cells carry none of these keys, so a video candidate here
  /// is never a misread book cell. The cell itself (not the unwrapped
  /// `video_data` entry) is returned, because the feed parser reads the
  /// series identity off the cell.
  static Map<String, dynamic>? _firstVideo(Map<dynamic, dynamic> cell) {
    final raw = cell['video_data'];
    if (raw is List || raw is Map) {
      return Map<String, dynamic>.from(cell);
    }
    for (final key in const ['series_id_str', 'pseries_id', 'video_id']) {
      final value = cell[key];
      if (value != null && '$value'.trim().isNotEmpty) {
        return Map<String, dynamic>.from(cell);
      }
    }
    return null;
  }

  /// Builds a drama-board entry from a video-shaped cell via the same parser
  /// the feed uses, so drama cells follow the feed's verified field
  /// conventions. Returns null when the cell carries no usable series
  /// identity — a bare episode without its series is not openable.
  static RankEntry? _videoEntry(Map<String, dynamic> cell, int position) {
    final item = MediaItem.fromRaw(cell);
    if (!isVideoKind(item.kind)) return null;
    final seriesId = item.seriesId ?? '';
    if (seriesId.isEmpty) return null;
    return RankEntry(
      position: position,
      id: item.id,
      title: item.title,
      cover: item.cover,
      author: item.author,
      category: item.categories.isNotEmpty ? item.categories.first : '',
      kind: item.kind,
      seriesId: seriesId,
    );
  }

  /// Depth-first search for the first card that carries `rank_with_category_data`.
  static Map<String, dynamic>? _findRankCard(dynamic node, int depth) {
    if (depth > 12 || node == null) return null;
    if (node is List) {
      for (final child in node) {
        final found = _findRankCard(child, depth + 1);
        if (found != null) return found;
      }
      return null;
    }
    if (node is! Map) return null;
    if (node['rank_with_category_data'] is Map) {
      return Map<String, dynamic>.from(node);
    }
    for (final value in node.values) {
      final found = _findRankCard(value, depth + 1);
      if (found != null) return found;
    }
    return null;
  }
}

String _string(dynamic value) => value == null ? '' : '$value'.trim();

int _int(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

extension _IfEmpty on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
