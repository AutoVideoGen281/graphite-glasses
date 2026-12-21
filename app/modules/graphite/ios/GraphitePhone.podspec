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
  # Speech comes from scripts/get-speech.sh, in a folder git ignores: the models, the voices, sherpa-onnx's frameworks
  # and its Swift file (Vendor/sherpa/SherpaOnnx.swift, picked up by source_files).
  s.resources      = ['LukasKit/*.pcm', 'Vendor/models/*.bin', 'Vendor/piper']
  s.frameworks     = 'CoreBluetooth', 'AuthenticationServices', 'Network', 'Security', 'ImageIO', 'UniformTypeIdentifiers', 'AVFoundation', 'Accelerate'
  # Telegram's library. scripts/get-tdlib.sh puts it here; it isn't in git.
  s.vendored_frameworks = ['Vendor/TDLibFramework.xcframework', 'Vendor/whisper.xcframework', 'Vendor/SherpaOnnxC.xcframework', 'Vendor/onnxruntime.xcframework']
  s.libraries      = 'c++', 'z'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
