#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

root = File.expand_path('../..', __dir__)
Dir.mktmpdir('museterm-read-copy-') do |build|
  developer, status = Open3.capture2('xcode-select', '-p')
  abort 'Xcode developer directory is unavailable' unless status.success?
  platform = File.join(developer.strip, 'Platforms/MacOSX.platform/Developer')
  frameworks = File.join(platform, 'Library/Frameworks')
  libraries = File.join(platform, 'usr/lib')
  sources = %w[Localization RunbookSensitiveRedactor TerminalSecretBoundary MuseTermSecretVault MuseTermSecretsSettings]
    .map { |name| File.join(root, 'museterm', "#{name}.swift") }
  executable = File.join(build, 'secret-read-copy-tests')
  command = ['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', '-default-isolation', 'MainActor',
             '-F', frameworks, '-I', libraries, '-L', libraries,
             '-Xlinker', '-rpath', '-Xlinker', frameworks,
             '-Xlinker', '-rpath', '-Xlinker', libraries,
             *sources, File.join(__dir__, 'museterm_secret_read_copy_tests.swift'), '-o', executable]
  abort 'Secret read/copy regression compilation failed' unless system(*command)
  abort 'Secret read/copy regression failed' unless system(executable)
end
