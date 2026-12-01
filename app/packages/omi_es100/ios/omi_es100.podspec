Pod::Spec.new do |s|
  s.name = 'omi_es100'
  s.version = '0.1.0'
  s.summary = 'ES100 iOS device and recording bridge'
  s.homepage = 'https://github.com/BasedHardware/omi'
  s.license = { :type => 'Proprietary' }
  s.author = 'Omi'
  s.source = { :path => '.' }
  s.source_files = 'Classes/*.{h,m}'
  s.platform = :ios, '15.1'
  s.static_framework = true
  s.preserve_paths = 'Vendor/UTEBluetoothRYApi.framework'
  # Vendor ships a static iPhone archive. Keep the simulator graph linkable.
  search = '"${PODS_ROOT}/../.symlinks/plugins/omi_es100/ios/Vendor"'
  s.pod_target_xcconfig = { 'FRAMEWORK_SEARCH_PATHS[sdk=iphoneos*]' => "$(inherited) #{search}" }
  s.user_target_xcconfig = {
    'FRAMEWORK_SEARCH_PATHS[sdk=iphoneos*]' => "$(inherited) #{search}",
    'OTHER_LDFLAGS[sdk=iphoneos*]' => '$(inherited) -framework UTEBluetoothRYApi'
  }
  s.dependency 'Flutter'
  s.dependency 'iOSOTAJL', '1.2.5'
  s.dependency 'MJExtension', '~> 3.4'
  s.dependency 'SocketRocket', '~> 0.7'
  s.dependency 'SSZipArchive', '~> 2.4'
end
