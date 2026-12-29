require_relative "lib/spindle/version"

Gem::Specification.new do |spec|
  spec.name = "spin-dle"
  spec.version = Spindle::VERSION
  spec.authors = ["Ruby Spins"]
  spec.summary = "Runs every process in a Procfile and stops them cleanly, on a laptop or as process 1 in a container."
  spec.description = "spindle starts an app's server, job workers and dev tools together, labels their output, " \
                     "and stops them all when one ends. It runs on CRuby and compiles to one native binary with Spinel."
  spec.license = "MIT"
  spec.homepage = "https://github.com/rubyspins/spin-dle"
  spec.metadata = { "changelog_uri" => "https://github.com/rubyspins/spin-dle/blob/main/CHANGELOG.md",
                    "source_code_uri" => "https://github.com/rubyspins/spin-dle",
                    "rubygems_mfa_required" => "true" }
  spec.required_ruby_version = ">= 3.2"

  # Explicit file list works before the first git commit and ships both require spellings.
  spec.files = [
    "LICENSE",
    "README.md",
    "CHANGELOG.md",
    "exe/spindle",
    "bin/spindle.rb",
    "spin.toml",
    "spin-dle.rb",
    "spindle.rb",
    *Dir.glob("lib/**/*.rb", base: __dir__).sort,
    *Dir.glob("sig/**/*.rbs", base: __dir__).sort
  ].uniq
  spec.bindir = "exe"
  spec.executables = ["spindle"]
  spec.require_paths = ["lib"]
  # rbs -I sig validate checks the signatures in sig/ (bin/verify runs it).
  spec.add_development_dependency "rbs", ">= 3.4", "< 5"
end
