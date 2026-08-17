# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

require "rubocop/rake_task"

RuboCop::RakeTask.new

# RDoc stopped being a default gem in Ruby 4, so it is not guaranteed to be
# present. Guard the require: a bundle without it should still run spec and
# rubocop rather than failing to load the Rakefile at all.
begin
  require "rdoc/task"
  require_relative "lib/payment_kit/version"

  # rake rdoc → doc/, rake rerdoc → rebuild from scratch, rake clobber_rdoc → remove.
  RDoc::Task.new do |rdoc|
    rdoc.rdoc_dir = "doc"
    rdoc.title = "PaymentKit #{PaymentKit::VERSION}"
    rdoc.main = "README.md"

    # app/ carries the optional Rails webhook controller; the architecture reviews
    # at the repo root are research notes about other libraries, not API docs.
    rdoc.rdoc_files.include("README.md", "CHANGELOG.md", "LICENSE.txt",
                            "lib/**/*.rb", "app/**/*.rb")

    rdoc.options << "--line-numbers"
    rdoc.options << "--hyperlink-all"
    rdoc.options << "--charset=UTF-8"
  end
rescue LoadError
  desc "Generate the API reference (requires the rdoc gem)"
  task :rdoc do
    abort 'RDoc is not available. Add `gem "rdoc"` to your Gemfile, then run bundle install.'
  end
end

task default: %i[spec rubocop]
