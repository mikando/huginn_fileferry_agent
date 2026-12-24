#!/bin/bash
set -euo pipefail
export APP_SECRET_TOKEN="$(ruby -rsecurerandom -e 'print SecureRandom.hex(64)')"
mkdir -p /app/vendor/cache
cd /plugin
gem build huginn_fileferry_agent.gemspec --strict --output /app/vendor/cache/huginn_fileferry_agent-1.0.0.gem
cd /app
export ADDITIONAL_GEMS='huginn_fileferry_agent(= 1.0.0)'
bundle install --local --quiet
bundle exec rake db:migrate > /tmp/fileferry-migrations.log
bundle exec rails runner /plugin/test/agents_test.rb
