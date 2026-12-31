Pod::Spec.new do |s|
  s.name = 'net_corgi'
  s.version = '0.2.0'
  s.summary = 'NetCorgi 调试规则的系统文件选择器。'
  s.homepage = 'https://github.com/TooWhiteT/NetCorgi'
  s.license = { :type => 'MIT', :file => '../LICENSE' }
  s.author = 'NetCorgi contributors'
  s.source = { :path => '.' }
  s.source_files = 'net_corgi/Sources/net_corgi/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.swift_version = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
