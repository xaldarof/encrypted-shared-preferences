Pod::Spec.new do |s|
  s.name             = 'encrypt_shared_preferences'
  s.version          = '2.0.0'
  s.summary          = 'Native encrypted storage engine for encrypt_shared_preferences.'
  s.description      = <<-DESC
Keychain-protected AES-256-GCM storage backing StorageBackend.native.
                       DESC
  s.homepage         = 'https://github.com/xaldarof/encrypted-shared-preferences'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'encrypt_shared_preferences authors' => 'https://github.com/xaldarof/encrypted-shared-preferences' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  # Flutter's iOS floor. The native backend itself needs iOS 13 (CryptoKit)
  # and reports itself unavailable below it; raising this would break
  # `pod install` for apps that still target iOS 12.
  s.platform = :ios, '12.0'
  s.frameworks = 'CryptoKit', 'Security'
  s.weak_frameworks = 'CryptoKit'

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
