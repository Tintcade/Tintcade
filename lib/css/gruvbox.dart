/// A theme to start from: the dark Gruvbox colours with yellow in front, and
/// no round corners.
const cssGruvbox = '''
/* Gruvbox dark, yellow, hard corners */

:root {
  --primary: #fabd2f;
  --on-primary: #282828;
  --primary-container: #7a5510;
  --on-primary-container: #fbf1c7;
  --inverse-primary: #b57614;

  --secondary: #d5c4a1;
  --on-secondary: #282828;
  --secondary-container: #504945;
  --on-secondary-container: #ebdbb2;

  --tertiary: #fe8019;
  --on-tertiary: #282828;
  --tertiary-container: #6b3410;
  --on-tertiary-container: #fbf1c7;

  --online: #b8bb26;
  --error: #fb4934;
  --on-error: #282828;
  --error-container: #9d0006;
  --on-error-container: #fbf1c7;

  --surface: #1d2021;
  --on-surface: #ebdbb2;
  --surface-variant: #504945;
  --on-surface-variant: #bdae93;
  --outline: #7c6f64;
  --outline-variant: #504945;
  --surface-container-lowest: #171a1b;
  --surface-container-low: #232526;
  --surface-container: #282828;
  --surface-container-high: #32302f;
  --surface-container-highest: #3c3836;
  --inverse-surface: #ebdbb2;
  --inverse-on-surface: #282828;
  --download-card: #7a5510;
  --download-button: #504945;
  --art-title: #fbf1c7;

  --radius-xs: 0;
  --radius-s: 0;
  --radius-m: 0;
  --radius-l: 0;
  --radius-xl: 0;
  --radius-full: 0;
  --radius-thumbnail: 0;
  --radius-download-row: 0;
}

@media app {
  * { border-radius: 0 }
  dock, dialog, menu, toast, search-results { border: 1px solid #7c6f64 }
  search-field, search-box, message-field { border: 1px solid #504945 }
  bubble.theirs { background: #3c3836 }
  h1 { color: #fabd2f }
}

@media overlay {
  .scrim { background-color: rgba(29, 32, 33, 0.6) }
  .panel, .strip, .pill, .popup-menu, .notice { border: 1px solid #7c6f64 }
  .panel-title, .game-title { color: #fabd2f }
}
''';
