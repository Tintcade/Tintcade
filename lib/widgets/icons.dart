import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

const _symbolIcons = <String, IconData>{
  'account_balance_wallet': Icons.account_balance_wallet_rounded,
  'account_circle': Icons.account_circle_rounded,
  'add': Icons.add_rounded,
  'arrow_back': Icons.arrow_back_rounded,
  'arrow_forward': Icons.arrow_forward_rounded,
  'calendar_month': Icons.calendar_month_rounded,
  'chat': Icons.chat_rounded,
  'check': Icons.check_rounded,
  'check_circle': Icons.check_circle_rounded,
  'close': Icons.close_rounded,
  'delete': Icons.delete_rounded,
  'download': Icons.download_rounded,
  'emoji_events': Icons.emoji_events_rounded,
  'error': Icons.error_rounded,
  'explore': Icons.explore_rounded,
  'face': Icons.sentiment_satisfied_rounded,
  'favorite': Icons.favorite_rounded,
  'folder_open': Icons.folder_open_rounded,
  'group': Icons.group_rounded,
  'home': Icons.home_rounded,
  'image': Icons.image_rounded,
  'keyboard_arrow_down': Icons.keyboard_arrow_down_rounded,
  'widgets': Icons.widgets_rounded,
  'lock': Icons.lock_rounded,
  'logout': Icons.logout_rounded,
  'more_horiz': Icons.more_horiz_rounded,
  'notifications': Icons.notifications_rounded,
  'open_in_new': Icons.open_in_new_rounded,
  'person': Icons.person_rounded,
  'keyboard_arrow_up': Icons.keyboard_arrow_up_rounded,
  'person_add': Icons.person_add_rounded,
  'pause': Icons.pause_rounded,
  'refresh': Icons.refresh_rounded,
  'play_arrow': Icons.play_arrow_rounded,
  'public': Icons.public_rounded,
  'push_pin': Icons.push_pin_rounded,
  'schedule': Icons.schedule_rounded,
  'search': Icons.search_rounded,
  'send': Icons.send_rounded,
  'settings': Icons.settings_rounded,
  'sports_esports': Icons.sports_esports_rounded,
  'storage': Icons.storage_rounded,
  'storefront': Icons.storefront_rounded,
  'upload': Icons.upload_rounded,
  'verified': Icons.verified_rounded,
  'volume_off': Icons.volume_off_rounded,
  'volume_up': Icons.volume_up_rounded,
};

class StoreIcon extends StatelessWidget {
  const StoreIcon(this.store, {super.key, required this.size});

  final String store;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/stores/${store.toLowerCase()}.webp',
        width: size, height: size,
        semanticLabel: store == 'Epic' ? 'Epic Games' : store,
      );
}

class SymbolIcon extends StatelessWidget {
  const SymbolIcon(this.name, {super.key, this.size = 22, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? IconTheme.of(context).color ?? C.onSurface;
    return Icon(
      _symbolIcons[name] ?? Icons.help_outline_rounded,
      size: size,
      color: tint,
    );
  }
}

