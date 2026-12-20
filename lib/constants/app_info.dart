import 'package:flutter/foundation.dart';

class AppInfo {
  static const String version = '5.5.10';
  static const String buildNumber = '188';

  static const String gitCommit = String.fromEnvironment('GIT_COMMIT');
  static String get shortGitCommit =>
      gitCommit.length > 8 ? gitCommit.substring(0, 8) : gitCommit;

  /// The version shown to people; debug builds stay internal.
  static String get displayVersion => versionLabel();

  @visibleForTesting
  static String versionLabel({bool debug = kDebugMode}) =>
      debug ? 'Internal' : version;

  static const String appName = 'Froggy';
  static const String license = 'LGPL-3.0-only';
  static const String copyright = 'Created by SuperAMAN · © 2026';

  static const String mobileAuthor = 'SuperAMAN';

  static const String githubRepo = 'amangamer8529-dev/AuraMornye';
  static const String githubUrl = 'https://github.com/$githubRepo';

  /// Desktop packages are published here; the source stays in [githubRepo].
  static const String desktopGithubRepo = 'amangamer8529-dev/AuraMornye';
  static const String remoteConfigApiUrl = '';

  static const String kofiUrl = '';
  static const String githubSponsorsUrl = '';
}
