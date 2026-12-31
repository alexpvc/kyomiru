import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../data/ready_at_launch.dart';
import '../engine/engine.dart';
import '../widgets/layout.dart';
import '../widgets/show_card.dart';
import '../widgets/skeleton.dart';
import 'source_settings_screen.dart';

/// One installed source's catalogue: what's popular there, or search results.
/// Loads more pages as you scroll.
class SourceScreen extends StatefulWidget {
  const SourceScreen({super.key, required this.source, this.query = ''});

  final SourceInfo source;

  /// Start on these search results.
  final String query;

  @override
  State<SourceScreen> createState() => _SourceScreenState();
}

class _SourceScreenState extends State<SourceScreen> {
  final _shows = <SourceShow>[];
  int _page = 0;
  bool _hasNext = true;
  bool _loading = false;
  String? _error;
  late String _query = widget.query;
  late final _text = TextEditingController(text: widget.query);
  Timer? _debounce;

  /// Bumped on every new search, so answers to an older one are ignored.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    ReadyAtLaunch.instance.leaveIt();
    _loadMore();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasNext) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = _page + 1;
      final result =
          await (_query.isEmpty
                  ? Engine.popular(widget.source, next)
                  : Engine.search(widget.source, _query, next))
              .timeout(const Duration(seconds: 40));
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = next;
        _hasNext = result.hasNextPage && result.shows.isNotEmpty;
        _shows.addAll(result.shows);
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = sourceProblem(e));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      final q = text.trim();
      if (q == _query) return;
      setState(() {
        _generation++;
        _query = q;
        _shows.clear();
        _page = 0;
        _hasNext = true;
        _loading = false;
      });
      _loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final bottom = MediaQuery.paddingOf(context).bottom;

    Widget body;
    if (_shows.isEmpty && _loading) {
      body = GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: coverGridDelegate,
        itemCount: 9,
        itemBuilder: (_, _) => const SkeletonCard(),
      );
    } else if (_shows.isEmpty && _error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.source.name} didn\'t answer',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
              TextButton.icon(
                onPressed: _loadMore,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    } else if (_shows.isEmpty) {
      body = Center(
        child: Text(
          _query.isEmpty
              ? 'This source lists nothing'
              : 'No results for "$_query"',
          style: muted,
        ),
      );
    } else {
      body = NotificationListener<ScrollNotification>(
        // Fetch the next page a little before the end.
        onNotification: (n) {
          if (n.metrics.extentAfter < 600) _loadMore();
          return false;
        },
        child: GridView.builder(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + bottom),
          gridDelegate: coverGridDelegate,
          itemCount: _shows.length + (_loading ? 3 : 0),
          itemBuilder: (_, i) => i >= _shows.length
              ? const SkeletonCard()
              : ShowCard(source: widget.source, show: _shows[i]),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.source.name),
        actions: [
          IconButton(
            tooltip: 'Source settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SourceSettingsScreen(source: widget.source),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SearchBar(
              controller: _text,
              hintText: 'Search ${widget.source.name}',
              leading: const Icon(Icons.search_rounded),
              onChanged: _onSearch,
            ),
          ),
        ),
      ),
      body: PageBody(child: body),
    );
  }
}
