# frozen_string_literal: true

source "https://rubygems.org"

gemspec

group :development, :test do
  gem "debug", "~> 1.11"
  gem "rake", "~> 13.0"
  gem "rspec", "~> 3.12"
  # Coverage runs only on Ruby 4.1, so SimpleCov may drop support for other versions
  gem "simplecov", "~> 1.0", require: false, install_if: -> { RUBY_ENGINE == "ruby" && RUBY_VERSION.start_with?("4.1.") }
  gem "vcr", "~> 6.2"
  gem "warning", "~> 1.4"
  gem "webmock", "~> 6.0"
end
