# frozen_string_literal: true

module FileFerry
  module Credentials
    private

    # Credential names come only from agent configuration, never incoming events.
    def fileferry_credential(option)
      name = options[option].to_s.strip
      value = credential(name) unless name.empty?
      raise FileFerry::Error, "Set a valid #{option} in Huginn Credentials." if value.blank?

      value
    end

    def fileferry
      FileFerry::Client.new(fileferry_credential('upload_credential'))
    end
  end
end
