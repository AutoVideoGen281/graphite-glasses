// Puts the Telegram app ID and key into the build, from app/.env.local (see .env.example).
// They are never in git: the generated ios/ and android/ folders and .env.local are all ignored.
// Without them the app builds fine and Settings says Telegram isn't available in this build.
const { AndroidConfig, withAndroidManifest, withInfoPlist } = require('expo/config-plugins');

module.exports = function telegram(config) {
  const id = (process.env.TELEGRAM_API_ID ?? '').trim();
  const hash = (process.env.TELEGRAM_API_HASH ?? '').trim();
  config = withInfoPlist(config, (c) => {
    if (!id || !hash) console.warn('No Telegram app ID and key in app/.env.local, so this build has no Telegram.');
    c.modResults.GraphiteTelegramAPIID = id;
    c.modResults.GraphiteTelegramAPIHash = hash;
    return c;
  });
  config = withAndroidManifest(config, (c) => {
    const app = AndroidConfig.Manifest.getMainApplicationOrThrow(c.modResults);
    // The "id:" in front keeps Android from reading the number as an integer.
    AndroidConfig.Manifest.addMetaDataItemToMainApplication(app, 'graphite.telegram.api_id', id ? `id:${id}` : '');
    AndroidConfig.Manifest.addMetaDataItemToMainApplication(app, 'graphite.telegram.api_hash', hash);
    return c;
  });
  return config;
};
