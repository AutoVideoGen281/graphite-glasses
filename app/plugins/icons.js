// Two home screen icons, a black one and a white one, so the icon can follow the look chosen in Settings.
const fs = require('fs');
const path = require('path');
const { withAndroidManifest, withDangerousMod, withXcodeProject } = require('expo/config-plugins');

const ALIASES = [['IconDark', '@mipmap/ic_launcher', true], ['IconLight', '@mipmap/ic_launcher_light', false]];

module.exports = function icons(config) {
  config = withAndroidManifest(config, (c) => {
    const app = c.modResults.manifest.application[0];
    const main = app.activity.find((a) => a.$['android:name'] === '.MainActivity');
    // The launcher opens the app through one of the two entries below, not directly.
    main['intent-filter'] = main['intent-filter'].filter((f) => !(f.category || []).some((x) => x.$['android:name'] === 'android.intent.category.LAUNCHER'));
    app['activity-alias'] = ALIASES.map(([name, icon, on]) => ({
      $: { 'android:name': `com.graphiteglasses.graphite.${name}`, 'android:targetActivity': '.MainActivity', 'android:exported': 'true', 'android:enabled': String(on), 'android:icon': icon, 'android:roundIcon': icon },
      'intent-filter': [{ action: [{ $: { 'android:name': 'android.intent.action.MAIN' } }], category: [{ $: { 'android:name': 'android.intent.category.LAUNCHER' } }] }],
    }));
    return c;
  });
  config = withDangerousMod(config, ['android', (c) => {
    const res = path.join(c.modRequest.platformProjectRoot, 'app/src/main/res');
    fs.mkdirSync(path.join(res, 'drawable-nodpi'), { recursive: true });
    fs.copyFileSync(path.join(c.modRequest.projectRoot, 'assets/icon-android-light.png'), path.join(res, 'drawable-nodpi/ic_light_foreground.png'));
    fs.writeFileSync(path.join(res, 'mipmap-anydpi-v26/ic_launcher_light.xml'), `<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@android:color/white"/>
    <foreground android:drawable="@drawable/ic_light_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
`);
    return c;
  }]);
  config = withDangerousMod(config, ['ios', (c) => {
    const assets = path.join(c.modRequest.platformProjectRoot, c.modRequest.projectName, 'Images.xcassets');
    for (const [name, file] of [['AppIconLight', 'icon-light.png'], ['AppIconDark', 'icon.png']]) {
      const dir = path.join(assets, `${name}.appiconset`);
      fs.mkdirSync(dir, { recursive: true });
      fs.copyFileSync(path.join(c.modRequest.projectRoot, 'assets', file), path.join(dir, 'icon.png'));
      fs.writeFileSync(path.join(dir, 'Contents.json'), JSON.stringify({ images: [{ filename: 'icon.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }], info: { version: 1, author: 'expo' } }, null, 2));
    }
    return c;
  }]);
  return withXcodeProject(config, (c) => {
    const all = c.modResults.pbxXCBuildConfigurationSection();
    for (const k of Object.keys(all)) {
      const s = all[k].buildSettings;
      if (s && s.PRODUCT_NAME) s.ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = '"AppIconLight AppIconDark"';
    }
    return c;
  });
};
