# frozen_string_literal: true

# Runs every test with the bundle of the host in the current directory:
#
#   cd raiha && bundle exec ruby ../test/run.rb
#   cd quic-ruby && bundle exec ruby ../test/run.rb

Dir[File.join(__dir__, "**", "*_test.rb")].each { require it }
