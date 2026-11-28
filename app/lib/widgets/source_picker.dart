import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../data/episode_finder.dart';
import '../engine/engine.dart';
import 'net_image.dart';

/// Bottom sheet to pick the source and the right show on it by hand.
Future<void> showSourcePicker(BuildContext context, EpisodeFinder finder) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.85,
      child: Padding(
        // Stay above the keyboard.
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: _SourcePicker(finder: finder),
      ),
    ),
  );
}

class _SourcePicker extends StatefulWidget {
  const _SourcePicker({required this.finder});

  final EpisodeFinder finder;

  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  late final _text = TextEditingController(text: widget.finder.anime.title);
  late final _sources = Engine.sources.value.visible(
    adult: AppSettings.adultSources.value,
    manga: widget.finder.anime.manga,
  );
  late SourceInfo? _source = widget.finder.source ?? _sources.firstOrNull;
  Future<SourcePage>? _results;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _search() {
    final source = _source;
    final query = _text.text.trim();
    if (source == null) return;
    _results =
        (query.isEmpty
                ? Engine.popular(source, 1)
                : Engine.search(source, query, 1))
            .timeout(const Duration(seconds: 30));
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(_search);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text('Choose a source', style: theme.textTheme.titleMedium),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              for (final s in _sources)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${s.name} · ${languageName(s.lang)}'),
                    selected: s.key == _source?.key,
                    onSelected: (_) => setState(() {
                      _source = s;
                      _search();
                    }),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: SearchBar(
            controller: _text,
            hintText: 'Search this source',
            leading: const Icon(Icons.search_rounded),
            onChanged: _onChanged,
          ),
        ),
        Expanded(
          child: FutureBuilder<SourcePage>(
            future: _results,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${_source?.name} didn\'t answer', style: muted),
                      TextButton.icon(
                        onPressed: () => setState(_search),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                );
              }
              final shows = snap.data?.shows ?? const <SourceShow>[];
              if (shows.isEmpty) {
                return Center(
                  child: Text(
                    'Nothing found. Try a shorter title',
                    style: muted,
                  ),
                );
              }
              final current = widget.finder.link;
              return ListView.builder(
                padding: EdgeInsets.only(
                  bottom: 16 + MediaQuery.paddingOf(context).bottom,
                ),
                itemCount: shows.length,
                itemBuilder: (context, i) {
                  final show = shows[i];
                  final cover = show.cover;
                  final chosen =
                      current?.sourceKey == _source?.key &&
                      current?.show.url == show.url;
                  final blank = ColoredBox(color: scheme.surfaceContainerHigh);
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 40,
                        height: 56,
                        child: cover == null || !cover.startsWith('http')
                            ? blank
                            : NetImage(cover, placeholder: blank),
                      ),
                    ),
                    title: Text(
                      show.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: chosen
                        ? Icon(Icons.check_rounded, color: scheme.primary)
                        : null,
                    onTap: () {
                      widget.finder.choose(_source!, show);
                      Navigator.pop(context);
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
