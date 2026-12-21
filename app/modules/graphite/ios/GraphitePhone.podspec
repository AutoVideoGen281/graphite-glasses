Pod::Spec.new do |s|
  s.name           = 'GraphitePhone'
  s.version        = '0.1.0'
  s.summary        = 'The glasses link, ChatGPT and Telegram for the Graphite app'
  s.license        = 'MIT'
  s.author         = 'Graphite'
  s.homepage       = 'https://github.com/AutoVideoGen281/graphite-glasses'
  s.platforms      = { :ios => '17.0' }
  s.swift_version  = '5.9'
  s.source         = { git: '' }
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.source_files   = '**/*.swift'
  s.resources      = 'LukasKit/*.pcm'
  s.frameworks     = 'CoreBluetooth', 'AuthenticationServices', 'Network', 'Security', 'ImageIO', 'UniformTypeIdentifiers', 'AVFoundation'
  # Telegram's library. scripts/get-tdlib.sh puts it here; it isn't in git.
  s.vendored_frameworks = 'Vendor/TDLibFramework.xcframework'
  s.libraries      = 'c++', 'z'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
