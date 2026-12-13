import 'package:material_ui/material_ui.dart';

import 'note.dart';
import '../data/anilist_account.dart';
import '../data/profile.dart';
import 'net_image.dart';

/// Round avatar: the picture of a linked account, else your initial.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({super.key, this.radius = 18});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: Profile.instance,
      builder: (context, _) {
        final profile = Profile.instance;
        final initial = Text(
          profileInitial(profile.displayName),
          style: TextStyle(
            fontSize: radius * 0.9,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        );
        final url = profile.pictureUrl;
        return CircleAvatar(
          radius: radius,
          backgroundColor: scheme.surfaceContainerHigh,
          child: url == null
              ? initial
              : ClipOval(
                  child: SizedBox.square(
                    dimension: radius * 2,
                    child: NetImage(url, placeholder: initial),
                  ),
                ),
        );
      },
    );
  }
}

/// The avatar as a button that opens the profile sheet.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Profile.instance,
      builder: (context, _) => IconButton(
        tooltip: 'Profile: ${Profile.instance.displayName}',
        onPressed: () => showAccountSheet(context),
        icon: const AccountAvatar(),
      ),
    );
  }
}

/// Logs in with AniList, telling the user how it went.
Future<void> logInToAniList(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final user = await AniListAccount.instance.login();
    if (user != null) {
      messenger.note('Linked AniList as ${user.name}');
    }
  } catch (e) {
    messenger.note('AniList login didn\'t work: $e');
  }
}

/// Asks for a new profile name. Empty means "use the linked account's".
Future<void> editProfileName(BuildContext context) async {
  final profile = Profile.instance;
  final saved = await showDialog<String>(
    context: context,
    builder: (context) => _NameDialog(
      name: profile.name,
      fallback: profileName(typed: '', linked: profile.linked),
    ),
  );
  if (saved != null) profile.setName(saved);
}

/// Owns its text box, so the box lives until the dialog has fully closed.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name, required this.fallback});

  final String name;
  final String fallback;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Your name'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(hintText: widget.fallback),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Bottom sheet: your profile, and the accounts you can link to it.
Future<void> showAccountSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: ListenableBuilder(
          listenable: Profile.instance,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ProfileTile(radius: 28, inset: 24),
              const Divider(height: 24, indent: 24, endIndent: 24),
              const LinkedAccounts(inset: 24),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Picture, name and an Edit button.
class ProfileTile extends StatelessWidget {
  const ProfileTile({super.key, this.radius = 18, this.inset = 16});

  final double inset;

  final double radius;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Profile.instance,
      builder: (context, _) => ListTile(
        contentPadding: EdgeInsets.symmetric(horizontal: inset),
        leading: AccountAvatar(radius: radius),
        title: Text(Profile.instance.displayName),
        subtitle: const Text('Your profile on this phone'),
        trailing: TextButton(
          onPressed: () => editProfileName(context),
          child: const Text('Edit'),
        ),
        onTap: () => editProfileName(context),
      ),
    );
  }
}

/// "Linked accounts": AniList, MyAnimeList and Simkl, each optional.
class LinkedAccounts extends StatelessWidget {
  const LinkedAccounts({super.key, this.inset = 16});

  final double inset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([
        Profile.instance,
        AniListAccount.instance.syncProgress,
      ]),
      builder: (context, _) {
        final account = AniListAccount.instance;
        final user = account.user;
        final profile = Profile.instance;
        final linked = profile.linked;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 4),
              child: Text(
                'Linked accounts are optional. Your library and history '
                'always stay on this phone.',
                style: muted,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.symmetric(horizontal: inset),
              leading: const Icon(Icons.link_rounded),
              title: const Text('AniList'),
              subtitle: Text(
                user != null
                    ? 'Linked as ${user.name}'
                    : AniListAccount.supported
                    ? 'Not linked'
                    : 'Link it on the phone',
              ),
              trailing: !AniListAccount.supported
                  ? null
                  : user == null
                  ? FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 36),
                      ),
                      onPressed: () => logInToAniList(context),
                      child: const Text('Log in'),
                    )
                  : TextButton(
                      onPressed: account.logout,
                      child: const Text('Log out'),
                    ),
            ),
            if (user != null)
              SwitchListTile(
                contentPadding: EdgeInsets.symmetric(horizontal: inset),
                secondary: const Icon(Icons.sync_rounded),
                title: const Text('Sync progress to AniList'),
                subtitle: const Text(
                  'Default for every show. Change it for one show with the '
                  'sync button on its page.',
                ),
                value: account.syncProgress.value,
                onChanged: (v) => account.syncProgress.value = v,
              ),
            for (final s in [LinkedService.myAnimeList, LinkedService.simkl])
              ListTile(
                enabled: false,
                contentPadding: EdgeInsets.symmetric(horizontal: inset),
                leading: const Icon(Icons.link_rounded),
                title: Text(s.label),
                subtitle: const Text('Coming soon'),
              ),
            // Only worth asking once two accounts could give a picture.
            if (linked.where((a) => a.pictureUrl != null).length > 1)
              ListTile(
                contentPadding: EdgeInsets.symmetric(horizontal: inset),
                leading: const Icon(Icons.account_circle_outlined),
                title: const Text('Profile picture from'),
                trailing: DropdownButton<LinkedService>(
                  value:
                      linked
                          .where((a) => a.service == profile.pictureFrom)
                          .firstOrNull
                          ?.service ??
                      linked.first.service,
                  underline: const SizedBox(),
                  items: [
                    for (final a in linked)
                      if (a.pictureUrl != null)
                        DropdownMenuItem(
                          value: a.service,
                          child: Text(a.service.label),
                        ),
                  ],
                  onChanged: (s) {
                    if (s != null) profile.setPictureFrom(s);
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
