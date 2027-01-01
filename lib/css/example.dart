import '../tokens.dart';

String _hex(int color) =>
    '#${(color & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// What the editor starts with: every name there is, and nothing changed.
String cssExample() => '''
/* Rules count for the app and the overlay. To keep them to one of the two,
   put them into @media app { } or @media overlay { }. */

:root {
${colorTokens.map((token) => '  /* --${token.$1}: ${_hex(token.$2.toARGB32())}; */').join('\n')}
${sizeTokens.map((token) => '  /* --${token.$1}: ${token.$2.round()}px; */').join('\n')}
  /* --font-family: "Noto Sans"; */
  /* --font-scale: 1.1; */

  /* Less memory: pages are made again each time, fewer pictures are kept. */
  /* --keep-pages: none; */
  /* --picture-cache: 8; (MB) */
}

/* What gets display: none is never made. It loads nothing and needs no
   memory. */

@media app {
  /* Pages, also gone from the bar below:
  page#home, page#stores, page#friends, page#downloads { display: none } */

  /* Parts:
  search, bell, sidebar, wallet, library-sidebar, steam-panel, proton-badge, proton-chip,
  achievements-card, about-card, toast, picture { display: none } */

  /* Looks:
  window { background: linear-gradient(160deg, #1b1030, #0b0a0f) }
  button { border-radius: 8px }
  button:hover { opacity: .9 }
  button.filled { background: var(--tertiary); color: var(--on-tertiary) }
  game-card { border-radius: 4px; transition: 200ms }
  game-card:hover { transform: scale(1.03) }
  dock { border: 1px solid var(--outline) }
  downloads-button, shop-picker, store-bar, store-spotlight, store-category, store-row, store-preview,
  store-bar-item, store-menu-item, drop-panel, store-suggestion, store-hover, store-queue, browse-row,
  store-filters, store-filter, store-game, store-owned, offer, offer-price, store-about, store-addons,
  store-addon, store-facts, store-fact, store-score, store-languages, store-reviews, cart-item,
  store-calendar, playtest, friends-of-game, compare-row, activity-event, profile-item, points-item,
  card-set, family-request, family-member, award, award-game, other-computer, big-screensaver,
  most-played, requirements, curators, similar-games, community-card, screenshots, screenshot,
  recording, recording-screen, recording-line, recording-part, recording-end, recording-peek,
  soundtrack, soundtrack-player, key-field, layout-button,
  invite-link, bundle-item, demo, review-award, wish-place, workshop-button,
  storage-folder, storage-game, game-notes, game-note, cloud-file, server-row,
  plugin-row, plugin-card, update-card, report-text,
  history, history-button, inside-page, player-stats, player-stat,
  home-friends, home-download, home-week, home-achievement, game-banner, game-menu-item, stat-card, page-tab, pinned-game,
  pad-battery, pad-test, paired-device,
  friend-panel, chat-tab, command-palette, command, skeleton,
  couch-mode, couch-mode-button, big-top, big-tab, big-row, big-more, big-shelf, big-search, big-key, big-keyboard,
  big-friend, big-hints, pad-key,
  store-showcase, showcase-thumb, picture-viewer, trailer-controls, trailer-track, trailer-fill { }
  account, category, category-marker, collection-card, library-tool, cover-edit, news-toggle, library-top, category-game, tile-play { }
  stats-panel, stats-number, stats-hero, stats-favorite, saves-folder { }
  dialog, card, row, switch, chip, menu, friend, bubble { }
  h1, h2, h3, text { } */
}

@media overlay {
  /* Panels, also gone from the bar below:
  #overview, #achievements, #browser, #notes, #performance, #friends,
  #discussions, #controller, #screenshots, #music, #workshop, #settings,
  #assistant, #sound, #helper, #crosshair, #profile, #programs { display: none } */

  /* Looks:
  .scrim { background-color: rgba(0, 0, 0, .4) }
  .panel { border-radius: 12px; border: 1px solid #4a4458 }
  .panel-title { font-size: 18px }
  button.row, button.pill, button.filled, button.tonal, button.choice { }
  .game-title, .session, .clock, .shortcut, .field, .bubble, .notice { } */
}
''';
