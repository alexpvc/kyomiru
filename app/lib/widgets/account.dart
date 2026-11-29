import 'package:material_ui/material_ui.dart';

import 'note.dart';
import '../data/anilist_account.dart';
import 'net_image.dart';

/// Round avatar: your AniList picture when logged in, a person icon when not.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({super.key, this.radius = 18});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: AniListAccount.instance,
      builder: (context, _) {
        final user = AniListAccount.instance.user;
        final icon = Icon(
          Icons.person_outline_rounded,
          size: radius * 1.1,
          color: scheme.onSurfaceVariant,
        );
        final url = user?.avatarUrl;
        return CircleAvatar(
          radius: radius,
          backgroundColor: scheme.surfaceContainerHigh,
          child: url == null
              ? icon
              : ClipOval(
                  child: SizedBox.square(
                    dimension: radius * 2,
                    child: NetImage(url, placeholder: icon),
                  ),
                ),
        );
      },
    );
  }
}

/// The avatar as a button that opens the account sheet.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AniListAccount.instance,
      builder: (context, _) {
        final user = AniListAccount.instance.user;
        return IconButton(
          tooltip: user == null
              ? 'Log in with AniList'
              : 'Account: ${user.name}',
          onPressed: () => showAccountSheet(context),
          icon: const AccountAvatar(),
        );
      },
    );
  }
}

/// Logs in with AniList, telling the user how it went.
Future<void> logInToAniList(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final user = await AniListAccount.instance.login();
    if (user != null) {
      messenger.note('Logged in as ${user.name}');
    }
  } catch (e) {
    messenger.note('AniList login didn\'t work: $e');
  }
}

/// Bottom sheet: log in, or see who's logged in and log out.
Future<void> showAccountSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: ListenableBuilder(
          listenable: AniListAccount.instance,
          builder: (context, _) {
            final theme = Theme.of(context);
            final muted = theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            );
            final account = AniListAccount.instance;
            final user = account.user;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AccountAvatar(radius: 28),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user?.name ?? 'Not logged in',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user == null ? 'AniList' : 'AniList account',
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  user == null
                      ? 'Log in to see your AniList Watching list on Home and '
                            'keep your episode progress in sync. Your password '
                            'goes only to AniList.'
                      : 'Your in-app library stays on this phone; only '
                            'episode progress goes to AniList (you can turn '
                            'that off in Settings).',
                  style: muted,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: !AniListAccount.supported
                      ? Text('Log in on the phone', style: muted)
                      : user == null
                      ? FilledButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            logInToAniList(context);
                          },
                          child: const Text('Log in with AniList'),
                        )
                      : OutlinedButton(
                          onPressed: () async {
                            Navigator.pop(sheetContext);
                            await account.logout();
                          },
                          child: const Text('Log out'),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
