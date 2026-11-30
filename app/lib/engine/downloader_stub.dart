import '../data/downloads.dart';

class PhoneDownloader implements DownloadRunner {
  static Future<bool> allowFolders({required bool ask}) async => false;

  static Future<String?> pickFolder() async => null;

  @override
  Future<void> run(Download d, DownloadJob job) async =>
      throw 'Downloads work on the phone';

  @override
  String? location;

  @override
  Future<void> checkLocation(String? location) async {}

  @override
  Future<void> move(Download d) async {}

  @override
  Future<void> prepare() async {}

  @override
  Future<void> delete(Download d) async {}

  @override
  Future<bool> metered() async => false;

  @override
  Future<bool> exists(Download d) async => true;

  @override
  Future<int?> freeSpace() async => null;

  @override
  Future<void> status(
    String? title, {
    String text = '',
    double progress = 0,
  }) async {}
}
