require "simplecov"
SimpleCov.start { enable_coverage :branch }

require "sunat_emision"
Dir[File.join(__dir__, "support/*.rb")].each { |file| require file }

RSpec.configure do |config|
  config.include Receipts
  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
  # Those that talk to SUNAT's test service: SUNAT_BETA=1 bundle exec rspec
  config.filter_run_excluding :beta unless ENV["SUNAT_BETA"]
end
