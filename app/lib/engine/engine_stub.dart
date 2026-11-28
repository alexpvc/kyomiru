import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'repo_info.dart';

export 'repo_info.dart';

/// Browser preview: extensions can't run here.
class Engine {
  Engine._();

  static const supported = false;

  /// Why the engine isn't running, for showing in the UI.
  static String? get problem => 'Extensions only run on the phone';

  static Future<void> init() async {}

  static final ValueNotifier<List<RepoInfo>> repos = ValueNotifier(const []);

  static Future<RepoAdded> addRepo(String input) async =>
      throw const RepoError('Repositories can only be added on the phone');

  static Future<void> removeRepo(RepoInfo repo) async {}

  static final ValueNotifier<SourcesState> sources = ValueNotifier(
    const SourcesState(),
  );

  static Future<void> refreshSources() async {}

  static Future<void> install(
    SourceInfo source, {
    void Function(double)? onProgress,
  }) async =>
      throw const RepoError('Sources can only be installed on the phone');

  static Future<void> update(
    SourceInfo source, {
    void Function(double)? onProgress,
  }) async => throw const RepoError('Sources can only be updated on the phone');

  static Future<void> uninstall(SourceInfo source) async {}

  static Future<List<SourceSetting>> settings(SourceInfo source) async =>
      const [];

  static Future<void> saveSetting(
    SourceInfo source,
    SourceSetting setting,
    Object value,
  ) async {}

  static Future<SourcePage> popular(SourceInfo source, int page) async =>
      const SourcePage([]);

  static Future<List<SourceEpisode>> episodes(
    SourceInfo source,
    SourceShow show, {
    int total = 0,
  }) async => const [];

  static Future<List<SourceVideo>> videos(
    SourceInfo source,
    SourceEpisode episode,
  ) async => const [];

  static Future<List<SourcePageImage>> pages(
    SourceInfo source,
    SourceEpisode chapter,
  ) async => const [];

  static Future<Uint8List> pageBytes(SourcePageImage page) async =>
      throw const RepoError('Pages load on the phone');

  static Future<SourcePage> search(
    SourceInfo source,
    String query,
    int page,
  ) async => const SourcePage([]);
}
