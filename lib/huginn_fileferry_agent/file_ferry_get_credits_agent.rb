# frozen_string_literal: true

module Agents
  class FileFerryGetCreditsAgent < Agent
    include FormConfigurable
    include FileFerry::Credentials

    default_schedule 'every_1d'
    cannot_receive_events!

    description <<~MD
      Checks your FileFerry balance without creating a share. Save the upload token
      from FileFerry Settings in Huginn Credentials as **fileferry_upload_token**.
      Enter the credential name in **upload_credential**. Use a Trigger Agent
      to notify you when a balance falls below a threshold.
    MD

    event_description <<~MD
      Storage is measured in byte-days and download bandwidth in bytes.

          { "remainingStorageByteDays": 10485760, "remainingBandwidthBytes": 5242880 }
    MD

    form_configurable :upload_credential, type: :string

    def default_options
      { 'upload_credential' => 'fileferry_upload_token' }
    end

    def validate_options
      errors.add(:base, 'Enter an upload credential name.') if options['upload_credential'].blank?
    end

    def working?
      checked_without_error?
    end

    def check
      create_event payload: fileferry.credits
    rescue FileFerry::Error => e
      error(e.message)
    end
  end
end
