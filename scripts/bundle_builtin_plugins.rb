#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"

output_root = ARGV[0]
abort("usage: #{$PROGRAM_NAME} <output-bundled-plugins-dir>") if output_root.nil? || output_root.empty?

repo_root = File.expand_path("..", __dir__)
pet_sprites = %w[
  bear-girl code-shiba moon-rabbit robot-fox penguin fluffy-bear kung-fu-panda
  star-raccoon plant-robot space-sage sea-singer ape-commander relic-explorer
  neon-detective desert-oracle web-inventor paranormal-tech cyber-drifter
  whistle-captain antenna-botanist cosmic-scholar cosmic-downsizer
  feral-mechanic cloud-forge helpdesk-hero
].map { |name| "web/pets/#{name}.png" }

bundled_specs = [
  {
    dir: File.join(repo_root, "examples", "museterm-termbot"),
    files: %w[
      package.json worker.js tab-intent.js web/index.html web/models.js web/app.js web/styles.css
      web/markdown.js web/vendor/markdown-it.umd.min.js web/vendor/markdown-it-LICENSE.txt
    ]
  },
  {
    dir: File.join(repo_root, "examples", "museterm-agy-optimizer"),
    files: ["package.json", "dist/index.js"]
  },
  {
    dir: File.join(repo_root, "examples", "museterm-onboarding"),
    files: ["package.json", "web/index.html"]
  },
  {
    dir: File.join(repo_root, "examples", "museterm-pet-gummy-bunny"),
    files: ["package.json", "web/index.html"] + pet_sprites
  },
  {
    dir: File.join(repo_root, "examples", "museterm-paste-history"),
    files: [
      "package.json",
      "src/index.ts",
      "src/helpers.ts",
      "src/types.ts",
      "web/index.html",
      "web/app.js",
      "web/styles.css"
    ]
  },
  {
    dir: File.join(repo_root, "examples", "museterm-tetris"),
    files: [
      "package.json",
      "web/index.html",
      "web/assets/index-BOy7_k0a.css",
      "web/assets/index-Cn3lgK6C.js"
    ]
  },
  {
    dir: File.join(repo_root, "examples", "museterm-arcade"),
    files: [
      "package.json",
      "web/index.html",
      "web/assets/index-D_m_74di.css",
      "web/assets/index-HjViHO82.js",
      "web/assets/coastal-lighthouse-YRudbdM-.webp",
      "web/assets/moonlit-greenhouse-BkaCqT1X.webp",
      "web/assets/mountain-railway-B7VCKCse.webp"
    ]
  }
]

FileUtils.mkdir_p(output_root)

bundled_specs.each do |spec|
  source_dir = spec[:dir]
  package_path = File.join(source_dir, "package.json")
  abort("missing bundled plugin manifest: #{package_path}") unless File.file?(package_path)

  manifest = JSON.parse(File.read(package_path))
  package_id = manifest["name"]
  abort("invalid bundled plugin manifest in #{package_path}") if package_id.to_s.empty?

  dir_name = package_id.gsub("/", "__")
  dest_dir = File.join(output_root, dir_name)

  spec[:files].each do |rel_path|
    abort("unsafe bundled plugin relative path: #{rel_path}") if rel_path.start_with?("/") || rel_path.include?("..")
    src = File.join(source_dir, rel_path)
    abort("missing bundled plugin asset: #{src}") unless File.file?(src)
    dst = File.join(dest_dir, rel_path)
    FileUtils.mkdir_p(File.dirname(dst))
    FileUtils.cp(src, dst)
  end
end
