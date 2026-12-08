export const siteConfig = {
  appName: 'MASip',
  version: '1.0.0',
  dmgFilename: 'MASip-Universal.dmg',
  dmgSize: '10.6 MB',
  minMacOS: 'macOS 13 Ventura+',
  license: 'GNU GPLv3',

  siteUrl: 'https://ma-sip.vercel.app',
  githubUrl: 'https://github.com/minhanvo126-cyber/MASip',
  releasesUrl: 'https://github.com/minhanvo126-cyber/MASip/releases/tag/v1.0.0',
  downloadUrl: 'https://github.com/minhanvo126-cyber/MASip/releases/tag/v1.0.0',

  donation: {
    bankName: 'Techcombank',
    accountNumber: '3939392279',
    accountHolder: 'VO MINH AN',
    bankQrImage: './qr-techcombank.svg',
    cryptoNetwork: 'BEP20 (BNB Smart Chain)',
    cryptoTokens: 'USDT / USDC / BNB',
    cryptoAddress: '0xED3bAfbfc73dfbbC5b7D0a3905d07e0f5769e646',
    cryptoQrImage: './qr-bep20.svg',
  },

  contactEmail: 'hello@masip.app',

  // Optional Phase 2 web monetization slot (Google AdSense / EthicalAds / Carbon)
  enableAdSlot: false,
} as const;
