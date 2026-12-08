export const siteConfig = {
  appName: 'MASip',
  tagline: 'Free open-source SIP softphone for macOS',
  version: '1.0.0',
  dmgFilename: 'MASip-Universal.dmg',
  dmgSize: '10.6 MB',
  minMacOS: 'macOS 13 Ventura+',
  architectures: 'Apple Silicon (M1–M4) & Intel',
  license: 'GNU GPLv3',

  // Repository & Release links (update owner/repo if moved to an organization)
  githubUrl: 'https://github.com/minhanvo126-cyber/MASip',
  releasesUrl: 'https://github.com/minhanvo126-cyber/MASip/releases',
  downloadUrl: 'https://github.com/minhanvo126-cyber/MASip/releases/latest/download/MASip-Universal.dmg',

  // TODO (An): Replace with your actual Buy Me a Coffee link before going live!
  buyMeACoffeeUrl: 'https://buymeacoffee.com/masip',
  buyMeACoffeeLabel: 'Buy Me a Coffee',

  // Custom branded business build inquiries (e.g., team icon, pre-filled PBX & queues)
  contactEmail: 'hello@masip.app',

  // Optional Phase 2 web monetization slot (Google AdSense / EthicalAds / Carbon)
  // Keep false during initial launch to keep the landing page clean.
  enableAdSlot: false,
} as const;
