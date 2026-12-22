import 'package:anime_app/engine/repo_info.dart';
import 'package:flutter_test/flutter_test.dart';

SourceInfo src(String id, {required bool installed}) => SourceInfo(
  key: 'mangayomi:manga:$id',
  manga: true,
  name: id,
  lang: 'en',
  version: '1',
  kind: 'Mangayomi',
  repoUrl: '',
  installed: installed,
);

void main() {
  test('a source just installed is not listed twice in Browse', () {
    // Mid-refresh after an install: the new source is already installed,
    // but the old Available list still offers it.
    final state = SourcesState.listing(
      installed: [src('a', installed: true), src('new', installed: true)],
      available: [src('new', installed: false), src('b', installed: false)],
      loading: true,
    );
    expect(state.installed.map((s) => s.name), ['a', 'new']);
    expect(state.available.map((s) => s.name), ['b']);
    expect(state.loading, isTrue);
  });

  test('repeats are dropped', () {
    final state = SourcesState.listing(
      installed: [src('a', installed: true), src('a', installed: true)],
      available: [src('b', installed: false), src('b', installed: false)],
    );
    expect(state.installed, hasLength(1));
    expect(state.available, hasLength(1));
  });
}
