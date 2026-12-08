# This file is copied to spec/ when you run 'rails generate rspec:install'
require "spec_helper"
ENV["RAILS_ENV"] ||= "test"
require_relative "dummy/config/environment"
# Prevent database truncation if the environment is production
abort("The Rails environment is running in production mode!") if Rails.env.production?

# Rails 8 loads routes lazily. Devise defines controller methods when the routes are drawn.
Rails.application.reload_routes!
require "rspec/rails"
# Add additional requires below this line. Rails is not loaded until this point!

# Force Shakapacker compile
# `cd spec/dummy && RAILS_ENV=development bin/shakapacker && cd ..`

require "money-rails"
MoneyRails::Hooks.init

require "active_record_better_dependent_error_messages"
require "cancancan"
require "cancan/matchers"
require "devise"
require "factory_bot_rails"
require "js-routes"
require "pry-rails"
require "public_activity"
require "puma"
require "rspec/retry" if ENV["CI"]
require "shakapacker"
require "tretry"
require "waitutil"
require "webdrivers"
require "with_advisory_lock"

FactoryBot.definition_file_paths << "#{__dir__}/factories"
FactoryBot.find_definitions

Capybara.register_driver :headless_chrome do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.add_argument("--disable-dev-shm-usage")
  options.add_argument("--disable-gpu")
  options.add_argument("--headless=new")
  options.add_argument("--no-sandbox")
  options.add_option("goog:loggingPrefs", {browser: "ALL"})

  Capybara::Selenium::Driver.new(
    app,
    browser: :chrome,
    options:
  )
end

Capybara.register_driver :headless_firefox do |app|
  options = Selenium::WebDriver::Firefox::Options.new
  options.add_argument("-headless")
  options.add_argument("--width=1920")
  options.add_argument("--height=1080")

  Capybara::Selenium::Driver.new(
    app,
    browser: :firefox,
    options:
  )
end

# Requires supporting ruby files with custom matchers and macros, etc, in
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
Dir[File.join(__dir__, "support", "**", "*.rb")].each { |f| require f }

require "action_dispatch/system_test_case"
ActionDispatch::SystemTesting::TestHelpers::ScreenshotHelper.prepend(FirefoxSystemTestFailureHandling)

# Checks for pending migrations and applies them before tests are run.
# If you are not using ActiveRecord, you can remove this line.
# ActiveRecord::Migration.maintain_test_schema!

if ENV["CI"]
  Capybara.default_max_wait_time = 15
else
  Capybara.default_max_wait_time = 5
end

Capybara.server = :puma, {Silent: true}

ApiMaker::Configuration.current.on_test_error_log do |example:, log:| # rubocop:disable Lint/UnusedBlockArgument
  :ignore if log.message.include?("Can't perform a React state update on a component that hasn't mounted yet.")
end

RSpec.configure do |config|
  config.include ApiMaker::SpecHelper
  config.include FlashMessagesHelper, type: :system
  config.include FactoryBot::Syntax::Methods
  config.include Warden::Test::Helpers
  config.include WindowHelpers

  config.backtrace_exclusion_patterns << /\/\.rvm\//
  config.infer_spec_type_from_file_location!
  config.filter_rails_from_backtrace!
  config.use_transactional_fixtures = true

  if ENV["CI"]
    # RSpec retry
    config.display_try_failure_messages = true
    config.verbose_retry = true

    config.around :each, :retry do |example|
      example.run_with_retry retry: 3
    end

    # Callback to be run between retries
    config.retry_callback = proc do |ex|
      # Run some additional clean up task - can be filtered by example metadata
      Capybara.reset! if ex.metadata[:type] == :system
    end

    # Timeout after some time to avoid freezes
    config.around do |example|
      Timeout.timeout(30) do
        example.run
      end
    end
  end

  config.prepend_before(:each, type: :system) do
    if ENV["SELENIUM_DRIVER"] == "firefox"
      driven_by :headless_firefox
    else
      driven_by :headless_chrome
    end
  end

  config.before(:suite) do
    Warden.test_mode!
    ApiMaker::ModelsGeneratorService.execute!
  end

  config.before(type: :system) do
    # Capybara RSpec already resets sessions after each example; keep only the local size cache reset here.
    reset_window_size_cache
  end

  config.before do
    Warden.test_reset!
  end

  config.before(:each, type: :system) do |example|
    begin_browser_log_capture!

    if example.metadata[:mobile]
      # Size of a iPhone 12
      resize_to(414, 985)
    else
      resize_to(1920, 1080)
    end
  end

  config.after(:each, type: :system) do |example|
    if example.exception
      browser_log_artifact = write_browser_logs_artifact(example)
      puts "\n[Browser Logs]: #{browser_log_artifact}\n" if browser_log_artifact
    end
  end
end
