import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';

const _symbolIcons = <String, IconData>{
  'extension': Icons.extension_rounded,
  'movie': Icons.movie_rounded,
  'bookmark': Icons.bookmark_rounded,
  'content_cut': Icons.content_cut_rounded,
  'zoom_in': Icons.zoom_in_rounded,
  'zoom_out': Icons.zoom_out_rounded,
  'first_page': Icons.first_page_rounded,
  'last_page': Icons.last_page_rounded,
  'bug_report': Icons.bug_report_rounded,
  'system_update': Icons.system_update_alt_rounded,
  'account_balance_wallet': Icons.account_balance_wallet_rounded,
  'account_circle': Icons.account_circle_rounded,
  'add': Icons.add_rounded,
  'arrow_back': Icons.arrow_back_rounded,
  'arrow_forward': Icons.arrow_forward_rounded,
  'casino': Icons.casino_rounded,
  'apps': Icons.apps_rounded,
  'grid_view': Icons.grid_view_rounded,
  'crop_portrait': Icons.crop_portrait_rounded,
  'bolt': Icons.bolt_rounded,
  'filter_alt': Icons.filter_alt_rounded,
  'tune': Icons.tune_rounded,
  'sort': Icons.sort_rounded,
  'select_all': Icons.select_all_rounded,
  'calendar_month': Icons.calendar_month_rounded,
  'chat': Icons.chat_rounded,
  'check': Icons.check_rounded,
  'check_circle': Icons.check_circle_rounded,
  'circle': Icons.circle_outlined,
  'chevron_right': Icons.chevron_right_rounded,
  'map': Icons.map_rounded,
  'close': Icons.close_rounded,
  'cloud': Icons.cloud_rounded,
  'cloud_off': Icons.cloud_off_rounded,
  'visibility_off': Icons.visibility_off_rounded,
  'visibility': Icons.visibility_rounded,
  'block': Icons.block_rounded,
  'edit': Icons.edit_rounded,
  'drag_indicator': Icons.drag_indicator_rounded,
  'vertical_align_top': Icons.vertical_align_top_rounded,
  'delete': Icons.delete_rounded,
  'download': Icons.download_rounded,
  'emoji_events': Icons.emoji_events_rounded,
  'error': Icons.error_rounded,
  'explore': Icons.explore_rounded,
  'face': Icons.sentiment_satisfied_rounded,
  'favorite': Icons.favorite_rounded,
  'photo_library': Icons.photo_library_rounded,
  'music_note': Icons.music_note_rounded,
  'key': Icons.key_rounded,
  'menu_book': Icons.menu_book_rounded,
  'forum': Icons.forum_rounded,
  'folder_open': Icons.folder_open_rounded,
  'group': Icons.group_rounded,
  'home': Icons.home_rounded,
  'image': Icons.image_rounded,
  'newspaper': Icons.newspaper_rounded,
  'chevron_left': Icons.chevron_left_rounded,
  'keyboard_arrow_down': Icons.keyboard_arrow_down_rounded,
  'widgets': Icons.widgets_rounded,
  'lock': Icons.lock_rounded,
  'logout': Icons.logout_rounded,
  'more_horiz': Icons.more_horiz_rounded,
  'notifications': Icons.notifications_rounded,
  'open_in_new': Icons.open_in_new_rounded,
  'show_chart': Icons.show_chart_rounded,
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
  'computer': Icons.computer_rounded,
  'devices': Icons.devices_rounded,
  'storage': Icons.storage_rounded,
  'storefront': Icons.storefront_rounded,
  'inventory_2': Icons.inventory_2_rounded,
  'info': Icons.info_rounded,
  'timeline': Icons.timeline_rounded,
  'family_restroom': Icons.family_restroom_rounded,
  'style': Icons.style_rounded,
  'loyalty': Icons.loyalty_rounded,
  'compare_arrows': Icons.compare_arrows_rounded,
  'redeem': Icons.redeem_rounded,
  'rate_review': Icons.rate_review_rounded,
  'sell': Icons.sell_rounded,
  'swap_horiz': Icons.swap_horiz_rounded,
  'thumb_down': Icons.thumb_down_rounded,
  'thumb_up': Icons.thumb_up_rounded,
  'upload': Icons.upload_rounded,
  'verified': Icons.verified_rounded,
  'power_settings_new': Icons.power_settings_new_rounded,
  'bedtime': Icons.bedtime_rounded,
  'restart_alt': Icons.restart_alt_rounded,
  'sd_card': Icons.sd_card_rounded,
  'fullscreen': Icons.fullscreen_rounded,
  'fullscreen_exit': Icons.fullscreen_exit_rounded,
  'replay': Icons.replay_rounded,
  'volume_off': Icons.volume_off_rounded,
  'volume_up': Icons.volume_up_rounded,
};

class StoreIcon extends StatelessWidget {
  const StoreIcon(this.store, {super.key, required this.size});

  final String store;
  final double size;

  @override
  Widget build(BuildContext context) => store != 'Steam' && store != 'Epic'
      // The store of a plugin.
      ? SymbolIcon('extension', size: size)
      : Image.asset(
        'assets/stores/${store.toLowerCase()}.webp',
        width: size, height: size,
        // The pictures are white.
        color: C.light ? C.onSurface : null,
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
    var tint = color ?? IconTheme.of(context).color ?? C.onSurface;
    var size = this.size;
    if (css.active) {
      final scope = CssScope.of(context);
      final style = css.of(
        CssNode(
          'icon',
          id: name,
          states: CssPress.of(context),
          parent: scope?.node,
        ),
      );
      if (style['display'] == 'none') return const SizedBox.shrink();
      tint = cssColor(style['color'] ?? scope?.style?['color']) ?? tint;
      size = cssLength(style['font-size'], em: size) ?? size;
    }
    return Icon(
      _symbolIcons[name] ?? Icons.help_outline_rounded,
      size: size,
      color: tint,
    );
  }
}

