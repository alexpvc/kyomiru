import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartotsu_extension_bridge/player.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../data/anime.dart';
import '../data/downloads.dart';
import '../data/history.dart';
import '../data/matching.dart';
import '../data/playback.dart';
import '../data/progress.dart';
import '../data/ready_at_launch.dart';
import '../data/skip_times.dart';
import '../data/video_cache.dart';
import '../engine/engine.dart';
import '../theme.dart';
import '../widgets/motion.dart';
import '../widgets/net_image.dart';
import 'play_request.dart';
import 'window.dart';

/// Tests have no mpv: when set, videos go here instead of to a real player.
@visibleForTesting
void Function(SourceVideo video, Duration? at)? debugOpenVideo;

/// Counts players, so one that closed doesn't turn the next one's screen.
int _players = 0;

/// Opens the full-screen player, also when the episode is still being looked
/// for. Closes [request] when you leave.
Future<void> openPlayer(BuildContext context, PlayRequest request) async {
  final me = ++_players;
  ReadyAtLaunch.instance.leaveIt();
  final wasPortrait = MediaQuery.orientationOf(context) == Orientation.portrait;
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(builder: (_) => _PlayerScreen(request: request)),
  );
  request.close();
  // Turn back the way the phone was: a phone lying flat would otherwise stay
  // sideways. Then let it rotate freely again.
  if (wasPortrait) {
    if (me != _players) return;
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }
  if (me != _players) return;
  await SystemChrome.setPreferredOrientations(const []);
}

class _PlayerScreen extends StatefulWidget {
  const _PlayerScreen({required this.request});

  final PlayRequest request;

  @override
  State<_PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<_PlayerScreen>
    with WidgetsBindingObserver {
  Player? _player;
  VideoController? _video;
  final _subs = <StreamSubscription<void>>[];

  PlayRequest get _request => widget.request;

  /// What's playing; null while the episode is being looked for.
  late PlayList? _list = _request.list;
  late int _index = _list?.index ?? 0;

  Anime get _anime => _request.anime;
  String get _showKey => _list!.showKey;
  SourceInfo get _source => _list!.source;
  List<SourceEpisode> get _episodes => _list?.episodes ?? const [];

  List<SourceVideo> _videos = const [];
  SourceVideo? _current;

  /// Servers that failed for this episode, so they aren't tried again.
  final _failed = <SourceVideo>{};

  /// Use the source even when the episode is on this phone.
  bool _online = false;

  String? _problem;
  bool _finding = true;

  /// Set once the current video has shown something.
  bool _started = false;

  bool _controls = true;
  Timer? _hide;
  Timer? _giveUp;

  /// Where the seek bar is being dragged to.
  double? _drag;

  /// Bumped for every episode or server change, so late answers are ignored.
  int _generation = 0;

  /// Tracks that came inside the video itself (external files not included).
  Tracks? _inside;
  bool _tracksChosen = false;
  SourceTrack? _externalSub;
  SourceTrack? _externalAudio;

  /// Qualities the stream offers: height to bandwidth.
  Map<int, int> _qualities = const {};

  /// Stream quality to use (a height), null for the best.
  int? _height = wantedQuality(AppSettings.quality);

  /// Intro, ending and recap times for this episode (from AniSkip).
  List<SkipSpan> _skips = const [];
  bool _skipsAsked = false;

  /// The part you're in now, for the Skip button.
  SkipSpan? _skipNow;

  /// The episode was recorded as watched already.
  bool _recorded = false;
  DateTime _lastSave = DateTime.now();

  /// Seconds left before the next episode starts by itself.
  int? _countdown;
  Timer? _countdownTimer;

  /// Short message in the middle of the screen (skips, volume, resume).
  (IconData?, String)? _toast;
  Timer? _toastTimer;

  /// Seconds the picture has stood still while it should be playing. mpv
  /// doesn't report every stall (a slow jump, for one) as buffering.
  int _stalled = 0;
  Duration _lastSeen = Duration.zero;
  Timer? _watch;

  bool _pip = false;
  bool _pipSupported = false;
  bool _background = false;
  bool _fast = false;

  /// A swipe in progress: which side, and the value it is changing.
  bool? _swipeLeft;
  double? _swipeValue;

  static const _findTimeout = Duration(seconds: 40);
  static const _startTimeout = Duration(seconds: 40);

  /// The longest to look for the episode itself (searching several sources
  /// takes a while), so nothing ever loads forever.
  static const _lookTimeout = Duration(seconds: 90);

  SourceEpisode get _episode => _episodes[_index];
  bool get _hasNext => _index < _episodes.length - 1;
  bool get _playing => _player?.state.playing ?? false;

  String _labelOf(SourceEpisode e) {
    if (e.name.isNotEmpty) return e.name;
    final n = e.number;
    if (n == null) return 'Episode';
    return 'Episode ${n == n.roundToDouble() ? n.toInt() : n}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    PlayerWindow.listen(
      onPip: (on) {
        if (!mounted) return;
        setState(() => _pip = on);
        // Back from the floating window: show where things are.
        if (!on) _showControls();
      },
      onToggle: () => _player?.playOrPause(),
    );
    PlayerWindow.pipSupported().then((ok) {
      if (mounted) setState(() => _pipSupported = ok);
    });
    try {
      if (debugOpenVideo == null) _startPlayer();
      _request.addListener(_onRequest);
      if (_list == null) {
        _wait();
      } else {
        _findVideos();
      }
    } catch (e) {
      _finding = false;
      _problem = 'The player could not start: $e';
    }
  }

  void _startPlayer() {
    // The libmpv inside the app. (The engine's own Mpv.ensure() would
    // download another copy from its author's server.)
    MediaKit.ensureInitialized();
    // libass draws the styled subtitles fansubs use. Android gives it no
    // fonts, so the app brings one.
    final player = Player(
      configuration: const PlayerConfiguration(
        libass: true,
        libassAndroidFont: 'assets/fonts/roboto-regular.ttf',
        libassAndroidFontName: 'Roboto',
      ),
    );
    _player = player;
    _video = VideoController(player);
    _subs.addAll([
      player.stream.playing.listen((playing) {
        PlayerWindow.keepScreenOn(playing);
        if (!playing) {
          _savePosition();
          // A paused picture without controls looks frozen.
          if (_started && _countdown == null) _controls = true;
        }
        _updatePip();
        _scheduleHide();
        _refresh();
      }),
      player.stream.buffering.listen((_) => _refresh()),
      player.stream.completed.listen((done) {
        if (done) _onCompleted();
      }),
      player.stream.duration.listen((d) {
        if (d > Duration.zero) {
          _markStarted();
          _askSkips(d);
        }
      }),
      player.stream.width.listen((w) {
        if ((w ?? 0) > 0) _markStarted();
        _updatePip();
      }),
      player.stream.position.listen(_onPosition),
      player.stream.tracks.listen((t) {
        _chooseTracks(t);
        _refresh();
      }),
      player.stream.error.listen(_onError),
    ]);
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => _checkStall());
    _setSubtitleScale(Playback.subtitleScale);
  }

  // ------------------------------------------------ looking for the episode

  /// Waits for the episode, but not forever.
  void _wait() {
    _giveUp?.cancel();
    _giveUp = Timer(
      _lookTimeout,
      () => _request.failed('This is taking too long'),
    );
    // It may have failed before this screen was there.
    if (_request.problem != null) _onRequest();
  }

  void _onRequest() {
    if (!mounted) return;
    if (_list != null) return _takeNewer();
    final list = _request.list;
    if (list != null) {
      _giveUp?.cancel();
      _list = list;
      _index = list.index;
      _findVideos();
      return;
    }
    final problem = _request.problem;
    if (problem != null) _giveUp?.cancel();
    setState(() {
      _problem = problem;
      _finding = problem == null;
      _controls = true;
    });
  }

  @override
  void dispose() {
    // Not right now: the screens underneath can't redraw while this one is
    // being taken down.
    _savePosition(later: true);
    _request.removeListener(_onRequest);
    _generation++;
    _hide?.cancel();
    _giveUp?.cancel();
    _countdownTimer?.cancel();
    _toastTimer?.cancel();
    _watch?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    WidgetsBinding.instance.removeObserver(this);
    PlayerWindow.listen();
    PlayerWindow.setPip(playing: false, auto: false);
    PlayerWindow.keepScreenOn(false);
    PlayerWindow.setBrightness(null);
    _player?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (_background) {
      _savePosition();
      _cancelCountdown();
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// Swaps in the newer list around the episode that's playing.
  void _takeNewer() {
    final list = _list, newer = _request.newer;
    if (list == null || newer == null || identical(newer, list.episodes)) {
      return;
    }
    final now = _episode;
    var i = newer.indexWhere((e) => e.url == now.url);
    if (i < 0 && now.number != null) {
      i = newer.indexWhere((e) => e.number == now.number);
    }
    // It's gone from the list: keep the one it came from.
    if (i < 0) return;
    setState(() => _use(newer, i));
  }

  void _use(List<SourceEpisode> episodes, int index) {
    _list = PlayList(
      showKey: _showKey,
      source: _source,
      episodes: episodes,
      index: index,
    );
    _index = index;
  }

  // ------------------------------------------------------------- loading

  /// What to try when the source gives nothing; used once per episode.
  SecondTry? _secondTry;

  /// Waiting for the refreshed list before giving up.
  bool _checking = false;

  /// Nothing to play: one more try if the refreshed list has news, else says
  /// so. [empty]: the source gave no video at all.
  Future<void> _noVideo(
    String problem, {
    bool empty = false,
    bool onlyNewLink = false,
  }) async {
    final second = _secondTry;
    _secondTry = null;
    if (second != null) {
      final generation = ++_generation;
      setState(() {
        _finding = _checking = true;
        _problem = null;
        _started = false;
      });
      final again = await second();
      if (!mounted || generation != _generation) return;
      _checking = false;
      if (again != null && (!onlyNewLink || again.url != _episode.url)) {
        _use([..._episodes]..[_index] = again, _index);
        return _findVideos(fresh: true, again: true);
      }
      // Many sources give an empty answer when you're offline.
      final why = empty ? _request.refreshProblem?.call() : null;
      if (why != null) problem = '${_source.name}: $why';
    }
    setState(() {
      _finding = false;
      _controls = true;
      _problem = problem;
    });
  }

  /// The servers were asked for a while ago, so their links may be old.
  bool _fromCache = false;

  /// The next episode's servers have been asked for.
  bool _preparedNext = false;

  Future<void> _findVideos({bool fresh = false, bool again = false}) async {
    final generation = ++_generation;
    _checking = false;
    _secondTry = null;
    _giveUp?.cancel();
    _cancelCountdown();
    setState(() {
      _finding = true;
      _problem = null;
      _videos = const [];
      _current = null;
      _started = false;
      _recorded = false;
      _preparedNext = false;
      _controls = true;
      _failed.clear();
      _skips = const [];
      _skipsAsked = false;
      _skipNow = null;
    });
    await _player?.stop();
    final local = Downloads.instance.of(_showKey, _episode);
    if (local != null && local.done && !_online) {
      if (!mounted || generation != _generation) return;
      _request.answer();
      _videos = [local.asVideo];
      await _open(
        _videos.first,
        at: Playback.of(_showKey, _episode)?.position,
        resumed: true,
      );
      return;
    }
    if (!again) _secondTry = _request.watch?.call(_episode);
    try {
      final cache = VideoCache.instance;
      _fromCache = !fresh && cache.kept(_source, _episode) != null;
      final videos = await cache
          .get(_source, _episode, fresh: fresh)
          .timeout(_findTimeout);
      if (!mounted || generation != _generation) return;
      _request.answer();
      _videos = videos;
      if (videos.isEmpty) {
        await _noVideo(
          '${_source.name} has no video for this episode',
          empty: true,
        );
        return;
      }
      final quality = AppSettings.quality;
      await _open(
        pickVideo(
          videos,
          quality: quality,
          lastServer: Playback.serverFor(_source.key, quality),
        ),
        at: Playback.of(_showKey, _episode)?.position,
        resumed: true,
      );
    } catch (e) {
      if (!mounted || generation != _generation) return;
      _request.answer();
      await _noVideo(
        e is TimeoutException
            ? '${_source.name} took too long to answer'
            : '${_source.name}: ${sourceProblem(e)}',
      );
    }
  }

  Duration? _openedAt;
  bool _sayResumed = false;

  Future<void> _open(
    SourceVideo video, {
    Duration? at,
    bool resumed = false,
  }) async {
    final generation = ++_generation;
    final before = _current;
    _giveUp?.cancel();
    setState(() {
      _finding = false;
      _problem = null;
      _current = video;
      _started = false;
      _stalled = 0;
      _inside = null;
      _tracksChosen = false;
      _externalSub = null;
      _externalAudio = null;
      _openedAt = at;
      _sayResumed = resumed && at != null;
    });
    _giveUp = Timer(_startTimeout, () {
      if (generation == _generation && !_started) {
        _serverFailed('It took too long to start');
      }
    });
    try {
      // Clear the previous video first, so its last events don't count here.
      await _player?.stop();
      if (video != before || _qualities.isEmpty) {
        _qualities = const {};
        final reading = _readQualities(video);
        if (_height != null) {
          final found = await reading;
          if (!mounted || generation != _generation) return;
          _qualities = found;
        } else {
          // Nothing to choose, so don't wait for it.
          unawaited(
            reading.then((found) {
              if (!mounted || _current != video) return;
              setState(() => _qualities = found);
            }),
          );
        }
      }
      await _applyHeight();
      if (!mounted || generation != _generation) return;
      debugOpenVideo?.call(video, at);
      await _player?.open(
        Media(video.url, httpHeaders: video.headers, start: at),
      );
    } catch (e) {
      if (mounted && generation == _generation) _serverFailed('$e');
    }
  }

  void _markStarted() {
    if (_started || _current == null || _finding) return;
    _giveUp?.cancel();
    _failed.remove(_current);
    _started = true;
    final at = _openedAt;
    if (_sayResumed && at != null) {
      _say(Icons.history_rounded, 'Continuing from ${_time(at)}');
    }
    final tracks = _player?.state.tracks;
    if (tracks != null) _chooseTracks(tracks);
    _updatePip();
    _scheduleHide();
    _refresh();
  }

  static const _stallText = 'The video stopped loading';

  void _checkStall() {
    final player = _player;
    if (player == null) return;
    final at = player.state.position;
    final still =
        _started &&
        _playing &&
        !player.state.completed &&
        _countdown == null &&
        at == _lastSeen;
    _lastSeen = at;
    if (!still) {
      if (_stalled == 0) return;
      setState(() {
        _stalled = 0;
        if (_problem == _stallText) _problem = null;
      });
      return;
    }
    setState(() {
      _stalled++;
      if (_stalled >= 25 && _problem == null) {
        _problem = _stallText;
        _controls = true;
      }
    });
  }

  /// Try again: from the same spot when the video had started.
  void _retry() {
    if (_list == null) {
      _request.retry();
      if (_request.waiting) _wait();
      return;
    }
    final video = _current;
    if (video != null && _started) {
      _open(video, at: _player?.state.position);
    } else {
      _findVideos(fresh: true);
    }
  }

  /// mpv reports small problems too; only one that stops the video from
  /// starting counts.
  void _onError(String text) {
    debugPrint('Player: $text');
    final generation = _generation;
    Timer(const Duration(seconds: 4), () {
      if (mounted &&
          generation == _generation &&
          !_started &&
          _current != null) {
        _serverFailed(text);
      }
    });
  }

  /// Tries the next server; explains when there are none left.
  void _serverFailed(String why) {
    if (!mounted) return;
    _giveUp?.cancel();
    final current = _current;
    if (current != null) _failed.add(current);
    if (current != null && _isLocal(current)) {
      // The file is damaged or gone: stream it.
      _online = true;
      _findVideos();
      return;
    }
    final next = _videos.where((v) => !_failed.contains(v)).firstOrNull;
    if (next != null) {
      _open(next, at: _openedAt, resumed: _sayResumed);
      return;
    }
    if (_fromCache) {
      // Old links: ask again.
      _findVideos(fresh: true);
      return;
    }
    debugPrint('Player: gave up ($why)');
    _generation++;
    _player?.stop();
    _noVideo(
      _videos.length > 1
          ? 'None of the ${_videos.length} servers worked'
          : 'This video couldn\'t play. The server may be down',
      onlyNewLink: true,
    );
  }

  static bool _isLocal(SourceVideo v) => !v.url.startsWith('http');

  void _goTo(int index) {
    if (index < 0 || index >= _episodes.length) return;
    _savePosition();
    _online = false;
    _index = index;
    _findVideos();
  }

  // ------------------------------------------------- progress and autoplay

  /// Looks up the skippable parts once the episode's length is known.
  Future<void> _askSkips(Duration length) async {
    final id = _anime.id;
    if (_skipsAsked || id == null || _anime.manga) return;
    _skipsAsked = true;
    final generation = _generation;
    final spans = await SkipTimes.find(
      aniListId: id,
      episode: _episode.number,
      length: length,
    );
    if (!mounted || generation != _generation) return;
    _skips = spans;
  }

  void _skipPart() {
    final s = _skipNow;
    if (s == null) return;
    _player?.seek(s.end);
    setState(() => _skipNow = null);
  }

  void _onPosition(Duration position) {
    if (position > Duration.zero) _markStarted();
    if (!_started) return;
    final part = spanAt(_skips, position);
    if (part != _skipNow) setState(() => _skipNow = part);
    _prepareNext(position);
    final now = DateTime.now();
    if (now.difference(_lastSave) >= const Duration(seconds: 5)) {
      _savePosition(routine: true);
    }
  }

  /// Asks for the next episode's servers in the last stretch of this one, so
  /// it starts right away.
  void _prepareNext(Duration position) {
    final total = _player?.state.duration ?? Duration.zero;
    if (_preparedNext || !_hasNext || total <= Duration.zero) return;
    if (position < total * 0.8) return;
    _preparedNext = true;
    final current = _current;
    // Asking would stop the little server this video comes from.
    if (current != null && VideoCache.isInternal(current)) return;
    final next = _episodes[_index + 1];
    if (Downloads.instance.of(_showKey, next)?.done ?? false) return;
    unawaited(VideoCache.instance.prepare(_source, next));
  }

  /// Remembers where you are, and records the episode as watched near its
  /// end (library and, when sync is on for the show, AniList).
  void _savePosition({bool later = false, bool routine = false}) {
    final player = _player;
    if (player == null || !_started || _finding) return;
    _lastSave = DateTime.now();
    final position = player.state.position;
    final duration = player.state.duration;
    // Right after opening, mpv still says 0: don't forget the saved spot.
    final openedAt = _openedAt;
    if (position == Duration.zero && openedAt != null) return;
    final episode = _episode;
    final showKey = _showKey;
    final anime = _anime;
    void save() {
      Playback.save(showKey, episode, position, duration);
      if (isWatched(position, duration)) _record(anime, episode);
      // After the library, so this counts as the newer of the two.
      History.instance.record(
        anime,
        episode,
        position,
        duration,
        flush: !routine,
      );
    }

    if (later) {
      Future.microtask(save);
    } else {
      save();
    }
  }

  void _record(Anime anime, SourceEpisode episode) {
    if (_recorded) return;
    _recorded = true;
    final n = episode.number;
    if (!canMark(n, anime.episodes)) return;
    watchedUpTo(
      anime,
      n!.toInt(),
      onError: (m) {
        if (mounted) _say(null, m);
      },
    );
  }

  void _onCompleted() {
    final player = _player;
    if (player == null || !_started) return;
    // mpv also says "completed" when a stream breaks off early.
    if (!isWatched(player.state.position, player.state.duration)) {
      _showControls();
      return;
    }
    _savePosition();
    if (_hasNext && !_background) {
      _startCountdown();
    } else {
      _showControls();
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _countdown = 5;
      _controls = false;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (_countdown ?? 0) - 1;
      if (left <= 0) {
        t.cancel();
        _goTo(_index + 1);
      } else {
        setState(() => _countdown = left);
      }
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    if (_countdown == null) return;
    _countdown = null;
    _refresh();
  }

  // --------------------------------------------------- quality and tracks

  static List<T> _real<T>(List<T> all, String Function(T) id) => [
    for (final t in all)
      if (id(t) != 'auto' && id(t) != 'no') t,
  ];

  /// Qualities of the stream, best first.
  List<int> get _heights =>
      (_qualities.keys.toList()..sort()).reversed.toList();

  /// Reads an HLS stream's own list of qualities. (mpv only tells about the
  /// one it picked.)
  Future<Map<int, int>> _readQualities(SourceVideo v) async {
    if (!v.url.startsWith('http')) return const {};
    if (!v.url.toLowerCase().contains('m3u8')) return const {};
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(Uri.parse(v.url));
      v.headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return const {};
      final text = StringBuffer();
      await for (final part
          in res.transform(utf8.decoder).timeout(const Duration(seconds: 5))) {
        text.write(part);
        // A playlist of playlists is small; anything else isn't one.
        if (text.length > 200000) break;
      }
      return hlsQualities('$text');
    } catch (e) {
      debugPrint('Player: no quality list ($e)');
      return const {};
    } finally {
      client.close(force: true);
    }
  }

  /// Tells mpv which quality to take from the next stream it opens.
  Future<void> _applyHeight() async {
    final wanted = _height;
    final best = wanted == null ? null : closestQuality(_heights, wanted);
    await _setProperty(
      'hls-bitrate',
      best == null ? 'max' : '${_qualities[best]}',
    );
  }

  Future<void> _setProperty(String name, String value) async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.setProperty(name, value);
    } catch (e) {
      debugPrint('Player: $name failed ($e)');
    }
  }

  List<SubtitleTrack> get _insideSubs =>
      _real(_inside?.subtitle ?? const <SubtitleTrack>[], (t) => t.id);

  List<AudioTrack> get _insideAudio =>
      _real(_inside?.audio ?? const <AudioTrack>[], (t) => t.id);

  static String _trackLabel(String? title, String? language, String fallback) {
    final parts = [
      if (language?.isNotEmpty ?? false) languageName(language!),
      if (title?.isNotEmpty ?? false) title!,
    ];
    return parts.isEmpty ? fallback : parts.join(' · ');
  }

  String _subLabel(SubtitleTrack t) =>
      _trackLabel(t.title, t.language, 'Subtitles ${t.id}');

  /// Applies your quality and subtitle choices once the video's tracks are
  /// known.
  void _chooseTracks(Tracks tracks) {
    final player = _player;
    if (player == null || !_started || _tracksChosen) return;
    if (_real(tracks.video, (t) => t.id).isEmpty) return;
    _tracksChosen = true;
    _inside = tracks;

    final wanted = Playback.subtitle;
    final external = _current?.subtitles ?? const <SourceTrack>[];
    if (wanted == Playback.subtitlesOff) {
      player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final inside = _insideSubs;
    final pick = pickSubtitle([
      for (final t in inside) _subLabel(t),
      for (final t in external) t.label,
    ], wanted);
    if (pick == null) {
      // Nothing in your language: leave mpv's own choice, if any.
      if (inside.isEmpty && external.isNotEmpty) {
        _useExternalSub(external.first);
      }
    } else if (pick < inside.length) {
      player.setSubtitleTrack(inside[pick]);
    } else {
      _useExternalSub(external[pick - inside.length]);
    }
  }

  void _useExternalSub(SourceTrack t) {
    _externalSub = t;
    _player?.setSubtitleTrack(SubtitleTrack.uri(t.url, title: t.label));
  }

  Future<void> _setSubtitleScale(double scale) =>
      _setProperty('sub-scale', '$scale');

  Future<T?> _sheet<T>(Widget Function(BuildContext, StateSetter) list) async {
    _hide?.cancel();
    final r = await showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => Theme(
        data: _theme(context),
        child: StatefulBuilder(
          builder: (context, set) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.75,
              ),
              child: list(context, set),
            ),
          ),
        ),
      ),
    );
    if (mounted) _scheduleHide();
    return r;
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _choice(
    BuildContext context,
    String label, {
    required bool selected,
    required VoidCallback onTap,
    String? note,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
    title: Text(label),
    subtitle: note == null ? null : Text(note),
    trailing: selected
        ? Icon(
            Icons.check_rounded,
            color: Theme.of(context).colorScheme.primary,
          )
        : null,
    onTap: onTap,
  );

  Future<void> _pickServer() async {
    final heights = _heights;
    final heightBefore = _height;
    final picked = await _sheet<SourceVideo>(
      (context, set) => ListView(
        shrinkWrap: true,
        children: [
          if (heights.length > 1) ...[
            _heading(context, 'Quality'),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final h in [null, ...heights])
                    ChoiceChip(
                      label: Text(h == null ? 'Best' : '${h}p'),
                      selected: h == null
                          ? _height == null
                          : _height != null &&
                                closestQuality(heights, _height!) == h,
                      onSelected: (_) {
                        _height = h;
                        Navigator.pop(context, _current);
                      },
                    ),
                ],
              ),
            ),
          ],
          _heading(context, 'Server'),
          for (final v in _videos)
            _choice(
              context,
              v.label,
              selected: v == _current,
              note: _failed.contains(v) ? 'Didn\'t work' : null,
              onTap: () => Navigator.pop(context, v),
            ),
          if (_videos.length == 1 && _isLocal(_videos.first))
            _choice(
              context,
              'Stream from ${_source.name}',
              selected: false,
              onTap: () {
                Navigator.pop(context);
                _online = true;
                _savePosition();
                _findVideos();
              },
            ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == _current && _started) {
      // Same server: only reopen it when the quality changed.
      if (_height == heightBefore) return;
    } else if (!_isLocal(picked)) {
      Playback.saveServer(_source.key, AppSettings.quality, picked.label);
    }
    _failed.remove(picked);
    await _open(picked, at: _started ? _player?.state.position : _openedAt);
  }

  Future<void> _pickTracks() async {
    final player = _player;
    if (player == null) return;
    final external = _current?.subtitles ?? const <SourceTrack>[];
    final externalAudio = _current?.audios ?? const <SourceTrack>[];
    final audio = _insideAudio;
    await _sheet<void>((context, set) {
      final track = player.state.track;
      final off = track.subtitle.id == 'no' && _externalSub == null;
      // "auto" means mpv chose by itself: the first one inside the video.
      bool subOn(SubtitleTrack t) =>
          _externalSub == null &&
          (track.subtitle.id == t.id ||
              (track.subtitle.id == 'auto' && t == _insideSubs.first));
      bool audioOn(AudioTrack t) =>
          _externalAudio == null &&
          (track.audio.id == t.id ||
              (track.audio.id == 'auto' && t == audio.first));
      // Let mpv report the new track before redrawing the ticks.
      void later() => Timer(const Duration(milliseconds: 250), () {
        if (context.mounted) set(() {});
      });
      return ListView(
        shrinkWrap: true,
        children: [
          if (audio.length + externalAudio.length > 1) ...[
            _heading(context, 'Audio'),
            for (final t in audio)
              _choice(
                context,
                _trackLabel(t.title, t.language, 'Audio ${t.id}'),
                selected: audioOn(t),
                onTap: () {
                  _externalAudio = null;
                  player.setAudioTrack(t);
                  later();
                },
              ),
            for (final t in externalAudio)
              _choice(
                context,
                t.label.isEmpty ? 'Audio' : t.label,
                selected: _externalAudio == t,
                onTap: () {
                  _externalAudio = t;
                  player.setAudioTrack(AudioTrack.uri(t.url, title: t.label));
                  later();
                },
              ),
          ],
          _heading(context, 'Subtitles'),
          if (_insideSubs.isEmpty && external.isEmpty)
            const ListTile(
              contentPadding: EdgeInsets.symmetric(horizontal: 24),
              title: Text('This video has no subtitles to choose'),
            )
          else ...[
            _choice(
              context,
              'Off',
              selected: off,
              onTap: () {
                _externalSub = null;
                Playback.subtitle = Playback.subtitlesOff;
                player.setSubtitleTrack(SubtitleTrack.no());
                later();
              },
            ),
            for (final t in _insideSubs)
              _choice(
                context,
                _subLabel(t),
                selected: subOn(t),
                onTap: () {
                  _externalSub = null;
                  Playback.subtitle = _subLabel(t);
                  player.setSubtitleTrack(t);
                  later();
                },
              ),
            for (final t in external)
              _choice(
                context,
                t.label.isEmpty ? 'Subtitles' : t.label,
                selected: _externalSub == t,
                onTap: () {
                  Playback.subtitle = t.label;
                  _useExternalSub(t);
                  later();
                },
              ),
            _heading(context, 'Size'),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (label, scale) in const [
                    ('Small', 0.8),
                    ('Normal', 1.0),
                    ('Large', 1.25),
                    ('Huge', 1.6),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: Playback.subtitleScale == scale,
                      onSelected: (_) {
                        Playback.subtitleScale = scale;
                        _setSubtitleScale(scale);
                        set(() {});
                      },
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    });
  }

  // ------------------------------------------------------------ gestures

  void _say(IconData? icon, String text) {
    _toastTimer?.cancel();
    setState(() => _toast = (icon, text));
    _toastTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  Offset? _tapAt;

  void _onDoubleTap() {
    final x = _tapAt?.dx;
    if (x == null || !_started) return;
    final left = x < MediaQuery.sizeOf(context).width / 2;
    _skip(left ? -10 : 10);
    _say(
      left ? Icons.replay_10_rounded : Icons.forward_10_rounded,
      left ? '-10 s' : '+10 s',
    );
  }

  Future<void> _onSwipeStart(DragStartDetails d) async {
    final size = MediaQuery.sizeOf(context);
    _swipeValue = null;
    // Leave the edges to Android's own bars.
    final y = d.globalPosition.dy;
    if (y < 48 || y > size.height - 48) {
      _swipeLeft = null;
      return;
    }
    final left = d.globalPosition.dx < size.width / 2;
    _swipeLeft = left;
    final v = left
        ? await PlayerWindow.brightness()
        : await PlayerWindow.volume();
    if (_swipeLeft == left) _swipeValue = v;
  }

  void _onSwipeUpdate(DragUpdateDetails d) {
    final left = _swipeLeft;
    final value = _swipeValue;
    if (left == null || value == null) return;
    final travel = MediaQuery.sizeOf(context).height * 0.8;
    final v = (value - d.delta.dy / travel).clamp(0.0, 1.0);
    _swipeValue = v;
    if (left) {
      // Never fully dark: you couldn't find your way back.
      PlayerWindow.setBrightness(v < 0.01 ? 0.01 : v);
    } else {
      PlayerWindow.setVolume(v);
    }
    _say(
      left
          ? Icons.brightness_6_rounded
          : v == 0
          ? Icons.volume_off_rounded
          : Icons.volume_up_rounded,
      '${(v * 100).round()}%',
    );
  }

  void _onSwipeEnd() {
    _swipeLeft = null;
    _swipeValue = null;
  }

  void _setFast(bool on) {
    if (on && (!_started || !_playing)) return;
    if (on == _fast) return;
    setState(() => _fast = on);
    _player?.setRate(on ? 2 : 1);
  }

  // -------------------------------------------------- picture in picture

  void _updatePip() {
    if (!_pipSupported) return;
    final s = _player?.state;
    PlayerWindow.setPip(
      playing: _playing,
      auto: _started && _playing,
      width: s?.width ?? 16,
      height: s?.height ?? 9,
    );
  }

  Future<void> _enterPip() async {
    final s = _player?.state;
    final ok = await PlayerWindow.enterPip(
      playing: _playing,
      width: s?.width ?? 16,
      height: s?.height ?? 9,
    );
    if (!ok && mounted) _say(null, 'Picture-in-picture is turned off');
  }

  // ------------------------------------------------------------ controls

  /// Lifts subtitles above the seek bar while the controls are there.
  void _placeSubtitles() {
    if (_controls == _subtitlesUp) return;
    _subtitlesUp = _controls;
    unawaited(_setProperty('sub-pos', _controls ? '84' : '100'));
  }

  bool? _subtitlesUp;

  void _showControls() {
    if (!mounted) return;
    setState(() => _controls = true);
    _scheduleHide();
  }

  void _toggleControls() {
    if (_controls) {
      _hide?.cancel();
      setState(() => _controls = false);
    } else {
      _showControls();
    }
  }

  /// Hides the controls after a while, but only during playback.
  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && _started && _drag == null && _playing) {
        setState(() => _controls = false);
      }
    });
  }

  void _skip(int seconds) {
    final player = _player;
    if (player == null || !_started) return;
    _cancelCountdown();
    final total = player.state.duration;
    var to = player.state.position + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (total > Duration.zero && to > total) to = total;
    player.seek(to);
    _scheduleHide();
  }

  // The player is always dark, whatever the app's theme.
  ThemeData _theme(BuildContext context) =>
      AppTheme.build(Theme.of(context).colorScheme.primary, Brightness.dark);

  @override
  Widget build(BuildContext context) {
    _placeSubtitles();
    final video = _video;
    final busy =
        _problem == null &&
        _countdown == null &&
        (_finding ||
            !_started ||
            _stalled >= 2 ||
            (_player?.state.buffering ?? false));
    return Theme(
      data: _theme(context),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (video != null) Video(controller: video),
              if (!_pip)
                IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: Duration(
                      milliseconds: reduceMotion(context) ? 0 : 250,
                    ),
                    child: _started
                        ? const SizedBox.expand()
                        : _Backdrop(anime: _anime),
                  ),
                ),
              // The floating window shows only the picture.
              if (!_pip) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                  onDoubleTapDown: (d) => _tapAt = d.globalPosition,
                  onDoubleTap: _onDoubleTap,
                  onVerticalDragStart: _onSwipeStart,
                  onVerticalDragUpdate: _onSwipeUpdate,
                  onVerticalDragEnd: (_) => _onSwipeEnd(),
                  onVerticalDragCancel: _onSwipeEnd,
                  onLongPressStart: (_) => _setFast(true),
                  onLongPressEnd: (_) => _setFast(false),
                  onLongPressCancel: () => _setFast(false),
                ),
                if (busy) IgnorePointer(child: _busyView(context)),
                AnimatedOpacity(
                  opacity: _controls ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: AppTheme.ease,
                  child: IgnorePointer(
                    ignoring: !_controls,
                    child: _controlsView(context, busy: busy),
                  ),
                ),
                if (_fast) _pill(context, Icons.fast_forward_rounded, '2×'),
                if (!_fast && _toast != null)
                  _pill(context, _toast!.$1, _toast!.$2),
                if (_skipNow != null && _countdown == null && _problem == null)
                  _skipButton(context),
                if (_countdown != null) _countdownView(context),
                if (_problem != null) _problemView(context),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(BuildContext context, IconData? icon, String text) {
    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0, -0.6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xCC1E1E20),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: Colors.white),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    text,
                    style: const TextStyle(
                      color: Colors.white,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Stays up through the whole intro (or ending), controls or not.
  Widget _skipButton(BuildContext context) {
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          // Above the seek bar.
          padding: const EdgeInsets.only(bottom: 96),
          child: FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: _skipPart,
            icon: const Icon(Icons.fast_forward_rounded),
            label: Text(_skipNow!.kind.label),
          ),
        ),
      ),
    );
  }

  Widget _countdownView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      minimum: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.bottomRight,
        child: Container(
          width: 320,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Next episode in $_countdown',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _hasNext ? _labelOf(_episodes[_index + 1]) : '',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 40),
                      ),
                      onPressed: () => _goTo(_index + 1),
                      child: const Text('Play now'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                      ),
                      onPressed: () {
                        _cancelCountdown();
                        _showControls();
                      },
                      child: const Text('Cancel'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _label => _list == null ? _request.label : _labelOf(_episode);

  Widget _busyView(BuildContext context) {
    // A pause in the middle of a video: only the ring.
    if (_started) return const Center(child: _Ring());
    final text = _list == null
        ? _request.status
        : _checking
        ? 'Checking for a newer link…'
        : _finding
        ? 'Finding the video…'
        : _current?.label ?? '';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 72),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Ring(),
            if (_label.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                _label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: Colors.white),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _problemView(BuildContext context) {
    final retry = _list != null || _request.canRetry;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _problem!,
              textAlign: TextAlign.center,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                if (retry && (_player != null || debugOpenVideo != null))
                  FilledButton(onPressed: _retry, child: const Text('Retry')),
                if (_videos.length > 1)
                  OutlinedButton(
                    onPressed: _pickServer,
                    child: const Text('Servers'),
                  ),
                if (_request.overShowPage && !_started)
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Show page'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _controlsView(BuildContext context, {required bool busy}) {
    final player = _player;
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // Shade so white controls read on bright scenes. Taps pass through.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xB3000000),
                  Color(0x1A000000),
                  Color(0x1A000000),
                  Color(0xCC000000),
                ],
                stops: [0, 0.3, 0.65, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            children: [
              Row(
                children: [
                  _icon(
                    Icons.arrow_back_rounded,
                    'Back',
                    () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // While loading, it's in the middle.
                        if (!busy || _started)
                          Text(
                            _label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        Text(
                          _anime.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_started && _pipSupported)
                    _icon(
                      Icons.picture_in_picture_alt_rounded,
                      'Picture-in-picture',
                      _enterPip,
                    ),
                  if (_started)
                    _icon(
                      Icons.subtitles_outlined,
                      'Audio and subtitles',
                      _pickTracks,
                    ),
                  if (_videos.isNotEmpty)
                    _icon(
                      Icons.dns_outlined,
                      'Quality and servers',
                      _pickServer,
                    ),
                ],
              ),
              Expanded(
                child: _problem != null || !_started
                    ? const SizedBox()
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _icon(
                            Icons.replay_10_rounded,
                            'Back 10 seconds',
                            () => _skip(-10),
                            size: 36,
                          ),
                          const SizedBox(width: 40),
                          // The spinner takes this spot while buffering.
                          SizedBox.square(
                            dimension: 72,
                            child: busy
                                ? null
                                : _icon(
                                    _playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    _playing ? 'Pause' : 'Play',
                                    () => player?.playOrPause(),
                                    size: 52,
                                  ),
                          ),
                          const SizedBox(width: 40),
                          _icon(
                            Icons.forward_10_rounded,
                            'Forward 10 seconds',
                            () => _skip(10),
                            size: 36,
                          ),
                        ],
                      ),
              ),
              Row(
                children: [
                  _icon(
                    Icons.skip_previous_rounded,
                    'Previous episode',
                    _index > 0 ? () => _goTo(_index - 1) : null,
                  ),
                  Expanded(child: _seekBar(context)),
                  _icon(
                    Icons.skip_next_rounded,
                    'Next episode',
                    _hasNext ? () => _goTo(_index + 1) : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _icon(
    IconData icon,
    String label,
    VoidCallback? onPressed, {
    double size = 26,
  }) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    iconSize: size,
    style: IconButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white24,
    ),
    icon: Icon(icon),
  );

  Widget _seekBar(BuildContext context) {
    final player = _player;
    if (player == null) return const SizedBox(height: 48);
    const style = TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      builder: (context, _) {
        final total = _started ? player.state.duration : Duration.zero;
        final max = total.inMilliseconds.toDouble();
        final at = _started
            ? player.state.position.inMilliseconds.toDouble()
            : 0.0;
        final value = max <= 0 ? 0.0 : (_drag ?? at).clamp(0.0, max);
        final buffered = max <= 0
            ? 0.0
            : player.state.buffer.inMilliseconds.toDouble().clamp(0.0, max);
        return Row(
          children: [
            const SizedBox(width: 8),
            Text(_time(Duration(milliseconds: value.round())), style: style),
            Expanded(
              child: Slider(
                value: value,
                secondaryTrackValue: buffered,
                max: max <= 0 ? 1 : max,
                onChanged: max <= 0
                    ? null
                    : (v) {
                        _hide?.cancel();
                        _cancelCountdown();
                        setState(() => _drag = v);
                      },
                onChangeEnd: (v) async {
                  await player.seek(Duration(milliseconds: v.round()));
                  if (!mounted) return;
                  setState(() => _drag = null);
                  _scheduleHide();
                },
              ),
            ),
            Text(_time(total), style: style),
            const SizedBox(width: 8),
          ],
        );
      },
    );
  }

  /// 4:05 or 1:04:05.
  static String _time(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final m = d.inMinutes % 60;
    final s = two(d.inSeconds % 60);
    return d.inHours > 0 ? '${d.inHours}:${two(m)}:$s' : '$m:$s';
  }
}

/// The quiet "working on it" ring.
class _Ring extends StatelessWidget {
  const _Ring();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 36,
    child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white70),
  );
}

/// The show's own picture, dimmed, until the video starts.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.anime});

  final Anime anime;

  @override
  Widget build(BuildContext context) {
    final url = anime.bannerUrl ?? anime.coverUrl;
    const plain = ColoredBox(color: Colors.black);
    if (url == null) return const SizedBox.expand(child: plain);
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetImage(url, placeholder: plain),
          const ColoredBox(color: Color(0xC7000000)),
        ],
      ),
    );
  }
}
