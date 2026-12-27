class SampleGame {
  const SampleGame(this.title, this.store, this.installed, this.tool);
  final String title;
  final String store;
  final bool installed;
  final bool tool;
}

const sampleGames = [
  SampleGame('Geometry Dash', 'Steam', true, false),
  SampleGame('Fortnite', 'Epic', true, false),
  SampleGame('SteamVR', 'Steam', true, true),
  SampleGame('Rocket League', 'Epic', false, false),
  SampleGame('MIDLINE', 'Steam', true, false),
  SampleGame('MIDLINE / Epic', 'Epic', false, false),
];

