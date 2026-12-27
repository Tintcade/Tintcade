import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../tokens.dart';
import '../../widgets.dart';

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
    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: gs(24, weight: 700, color: C.onSurface),
              ),
              const SizedBox(height: 8),
              Text(
                'Pick a saved account or add another one.',
                style: gs(14,
                    lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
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
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Pressable(
                      onTap: () => Navigator.of(context).pop(account.id),
                      focusRadius: S.l,
                      semanticLabel: account.name,
                      builder: (context, state) {
                        final current = account.id == currentId;
                        final bg = current
                            ? C.secondaryContainer
                            : state.pressed
                                ? mix(C.onSurface, 0.12, C.surfaceContainerHigh)
                                : state.hovered
                                    ? mix(C.onSurface, 0.08, C.surfaceContainerHigh)
                                    : C.surfaceContainerHigh;
                        final fg = current
                            ? C.onSecondaryContainer
                            : C.onSurface;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(S.l),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                clipBehavior: Clip.antiAlias,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: C.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(S.m),
                                ),
                                child: account.avatar.isNotEmpty
                                    ? ArtImage(
                                        url: account.avatar,
                                        fit: BoxFit.cover,
                                      )
                                    : StoreIcon(store, size: 24),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  account.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: gs(16, weight: 600,
                                      lineHeight: 22 / 16, color: fg),
                                ),
                              ),
                              if (current) ...[
                                const SizedBox(width: 8),
                                SymbolIcon(
                                  'check',
                                  size: 20,
                                  color: C.onSecondaryContainer,
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              const SizedBox(height: 4),
              CssButton(
                label: 'Add another account',
                kind: CssButtonKind.tonal,
                icon: 'add',
                onTap: () =>
                    Navigator.of(context).pop(AccountPickerDialog.addAccount),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CssButton(
                    label: 'Cancel',
                    kind: CssButtonKind.text,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
