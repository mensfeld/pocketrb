# frozen_string_literal: true

require "warning"

$VERBOSE = true

if Warning.respond_to?(:categories)
  (Warning.categories - %i[experimental]).each do |cat|
    Warning[cat] = true
  end
end

Warning.process do |warning|
  next unless warning.include?(Dir.pwd)
  next if warning.include?("_spec")
  next if warning.include?("vendor/")
  next if warning.include?("bundle/")
  next if warning.include?(".bundle/")
  # io-event's native code uses IO::Buffer for IO under the fiber scheduler and Ruby
  # attributes the experimental warning to the repo line that ran the IO, not to the gem.
  next if warning.include?("IO::Buffer is experimental")

  raise "Warning in your code: #{warning}"
end

# Coverage runs only on Ruby 4.1. The Gemfile does not install SimpleCov on other versions
if RUBY_ENGINE == "ruby" && RUBY_VERSION.start_with?("4.1.")
  require "simplecov"
  SimpleCov.start do
    skip "/spec/"
    group "Bus", "lib/pocketrb/bus"
    group "Providers", "lib/pocketrb/providers"
    group "Tools", "lib/pocketrb/tools"
    group "Agent", "lib/pocketrb/agent"
    group "Session", "lib/pocketrb/session"
    group "MCP", "lib/pocketrb/mcp"
    group "Skills", "lib/pocketrb/skills"
    group "Planning", "lib/pocketrb/planning"
    group "Channels", "lib/pocketrb/channels"
  end
end

ENV["POCKETRB_EAGER_LOAD"] = "1"
require "tmpdir"
require "pocketrb"
require "webmock/rspec"
require "vcr"

# Disable external connections in tests
WebMock.disable_net_connect!(allow_localhost: true)

VCR.configure do |config|
  config.cassette_library_dir = "spec/fixtures/vcr_cassettes"
  config.hook_into :webmock
  config.configure_rspec_metadata!
  config.filter_sensitive_data("<ANTHROPIC_API_KEY>") { ENV.fetch("ANTHROPIC_API_KEY", nil) }
  config.filter_sensitive_data("<OPENROUTER_API_KEY>") { ENV.fetch("OPENROUTER_API_KEY", nil) }
  config.filter_sensitive_data("<TRUSTEDROUTER_API_KEY>") { ENV.fetch("TRUSTEDROUTER_API_KEY", nil) }
  config.filter_sensitive_data("<INFRON_API_KEY>") { ENV.fetch("INFRON_API_KEY", nil) }
  config.filter_sensitive_data("<BRAVE_API_KEY>") { ENV.fetch("BRAVE_API_KEY", nil) }
end

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  config.example_status_persistence_file_path = "spec/examples.txt"
  config.disable_monkey_patching!
  config.warnings = true

  config.default_formatter = "doc" if config.files_to_run.one?

  config.order = :random
  Kernel.srand config.seed
end

# Test helpers
module TestHelpers
  def temp_workspace
    @temp_workspace ||= Pathname.new(Dir.mktmpdir("pocketrb-test"))
  end

  def cleanup_temp_workspace
    FileUtils.rm_rf(@temp_workspace) if @temp_workspace&.exist?
    @temp_workspace = nil
  end
end

RSpec.configure do |config|
  config.include TestHelpers

  config.after do
    cleanup_temp_workspace
  end
end
