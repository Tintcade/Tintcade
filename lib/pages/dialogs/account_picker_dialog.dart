import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'picker_dialog.dart';

class AccountChoice {
  const AccountChoice({required this.id, required this.name, this.avatar = ''});

  final String id;
  final String name;
  final String avatar;
}

class AccountPickerDialog extends StatelessWidget {
  const AccountPickerDialog({
    super.key,
    required this.title,
    required this.store,
    required this.accounts,
    required this.currentId,
  });

  static const addAccount = '__add_account__';
  final String title;
  final String store;
  final List<AccountChoice> accounts;
  final String currentId;

  @override
  Widget build(BuildContext context) {
    return PickerDialog(
      title: title,
      description: 'Pick a saved account or add another one.',
      children: [
        if (accounts.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'No saved accounts yet.',
              style: gs(14, color: C.onSurfaceVariant),
            ),
          )
        else
          for (final account in accounts)
            PickerOption(
              label: account.name,
              selected: account.id == currentId,
              leading: account.avatar.isNotEmpty
                  ? ArtImage(url: account.avatar, fit: BoxFit.cover)
                  : StoreIcon(store, size: 24),
              trailing: account.id == currentId
                  ? const SymbolIcon(
                      'check',
                      size: 20,
                      color: C.onSecondaryContainer,
                    )
                  : null,
              onTap: () => Navigator.of(context).pop(account.id),
            ),
        const SizedBox(height: 4),
        CssButton(
          label: 'Add another account',
          kind: CssButtonKind.tonal,
          icon: 'add',
          onTap: () =>
              Navigator.of(context).pop(AccountPickerDialog.addAccount),
        ),
      ],
    );
  }
}
