import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/lyric_search_index.dart';
import 'package:coriander_player/library/lyric_search_models.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class UnionSearchResult {
  final String query;

  final List<Audio> audios = [];
  final List<Artist> artists = [];
  final List<Album> album = [];
  final List<LyricSearchMatch> lyrics = [];

  UnionSearchResult(this.query);

  factory UnionSearchResult.copyOf(UnionSearchResult source) =>
      UnionSearchResult(source.query)
        ..audios.addAll(source.audios)
        ..artists.addAll(source.artists)
        ..album.addAll(source.album)
        ..lyrics.addAll(source.lyrics);

  static UnionSearchResult search(
    String query, {
    LyricSearchIndex? lyricIndex,
  }) {
    final normalizedQuery = query.trim();
    final result = UnionSearchResult(normalizedQuery);
    if (normalizedQuery.isEmpty) return result;

    final queryInLowerCase = normalizedQuery.toLowerCase();
    final artistQueryInLowerCase =
        normalizeArtistName(normalizedQuery).toLowerCase();
    final library = AudioLibrary.instance;

    for (int i = 0; i < library.audioCollection.length; i++) {
      if (library.audioCollection[i].title
          .toLowerCase()
          .contains(queryInLowerCase)) {
        result.audios.add(library.audioCollection[i]);
      }
    }

    for (Artist item in library.artistCollection.values) {
      if (library.artistMatchesQuery(item, artistQueryInLowerCase)) {
        result.artists.add(item);
      }
    }

    for (Album item in library.albumCollection.values) {
      if (item.name.toLowerCase().contains(queryInLowerCase)) {
        result.album.add(item);
      }
    }
    result.lyrics.addAll(
      (lyricIndex ?? LyricSearchIndex.instance).search(
        normalizedQuery,
        library.audioCollection,
      ),
    );
    return result;
  }
}

class ShellSearch extends InheritedWidget {
  const ShellSearch(
      {super.key,
      required this.controller,
      required this.submit,
      required super.child});
  final TextEditingController controller;
  final ValueChanged<String> submit;

  static ShellSearch? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellSearch>();

  @override
  bool updateShouldNotify(ShellSearch oldWidget) =>
      controller != oldWidget.controller || submit != oldWidget.submit;
}

class LocalSearchField extends StatelessWidget {
  const LocalSearchField({
    super.key,
    required this.controller,
    required this.onSubmitted,
    this.focusNode,
    this.onTap,
    this.suffix,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final VoidCallback? onTap;
  final ValueChanged<String> onSubmitted;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      onFocusChange: HotkeysHelper.onFocusChanges,
      child: Tooltip(
        message: '搜索 (Ctrl+F)',
        child: SizedBox(
          height: 36,
          child: TextField(
            focusNode: focusNode,
            controller: controller,
            onTap: onTap,
            textInputAction: TextInputAction.search,
            textAlignVertical: TextAlignVertical.center,
            style: Theme.of(context).textTheme.bodyMedium,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor:
                  onTap == null ? scheme.surface : scheme.surfaceContainer,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              prefixIconConstraints: const BoxConstraints.tightFor(width: 40),
              prefixIcon: const Icon(Symbols.search, size: 19),
              suffixIconConstraints:
                  const BoxConstraints.tightFor(width: 36, height: 36),
              suffixIcon: suffix ??
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: controller,
                    builder: (_, value, child) =>
                        value.text.isEmpty ? const SizedBox.shrink() : child!,
                    child: IconButton(
                      tooltip: '清除搜索',
                      icon: const Icon(Symbols.close, size: 18),
                      onPressed: () => onSubmitted(''),
                    ),
                  ),
              hintText: MediaQuery.sizeOf(context).width <= 640
                  ? '搜索'
                  : '搜索歌曲、艺术家、专辑、歌词',
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide(color: scheme.primary)),
            ),
            onSubmitted: onSubmitted,
          ),
        ),
      ),
    );
  }
}

class SearchPage extends StatelessWidget {
  const SearchPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preference = AppPreference.instance;
    final search = ShellSearch.maybeOf(context)!.submit;
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('搜索本地音乐', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text('在顶部输入歌曲、艺术家、专辑或歌词，按回车搜索。',
                    style: theme.textTheme.bodyMedium),
                const SizedBox(height: 16),
                ValueListenableBuilder<List<String>>(
                  valueListenable: preference.recentSearches,
                  builder: (context, terms, _) => terms.isEmpty
                      ? const SizedBox.shrink()
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('最近搜索'),
                                TextButton(
                                  onPressed: () {
                                    preference.recentSearches.value = const [];
                                    preference.save();
                                  },
                                  child: const Text('清空记录'),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final term in terms)
                                  ActionChip(
                                    label: Text(term,
                                        overflow: TextOverflow.ellipsis),
                                    onPressed: () => search(term),
                                  ),
                              ],
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
