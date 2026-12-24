# frozen_string_literal: true

require 'stringio'

module Agents
  class FileFerryShareFileAgent < Agent
    include FormConfigurable
    include FileHandling
    include FileFerry::Credentials

    cannot_be_scheduled!
    consumes_file_pointer!

    MODES = %w[file text base64].freeze

    description <<~MD
      Shares one file per incoming event. Each successful share consumes FileFerry credits.

      Save your FileFerry upload token under **fileferry_upload_token** in Huginn Credentials.
      Set **upload_credential** to its name. For an optional download password, set
      **password_credential** to the name of a separate credential.

      * **file** reads signed Huginn file pointers. Leave **file_name** blank to use the original name.
      * **text** uses the UTF-8 text in **content**, for example {{ content }}.
      * **base64** decodes **content** before uploading. Set **file_name** for text and Base64.

      Set **keep_for_days** to 1–365. Use **logo_url** for an optional HTTPS logo.
      **direct_download** is off by default. Treat download links as private.
    MD

    event_description <<~MD
      Each successful upload emits a download URL, the name, the size in bytes and the retention period.

          { "downloadUrl": "https://example.org/download", "fileName": "report.csv", "fileSize": 70, "keepForDays": 1 }
    MD

    form_configurable :upload_credential, type: :string
    form_configurable :mode, type: :array, values: MODES
    form_configurable :file_name, type: :string
    form_configurable :content, type: :string
    form_configurable :keep_for_days, type: :string
    form_configurable :password_credential, type: :string
    form_configurable :logo_url, type: :string
    form_configurable :direct_download, type: :boolean

    def default_options
      {
        'upload_credential' => 'fileferry_upload_token',
        'mode' => 'file',
        'file_name' => '',
        'content' => '{{ content }}',
        'keep_for_days' => '1',
        'password_credential' => '',
        'logo_url' => '',
        'direct_download' => false
      }
    end

    def validate_options
      errors.add(:base, 'Enter an upload credential name.') if options['upload_credential'].blank?
      errors.add(:base, 'Choose file, text or base64 mode.') unless MODES.include?(options['mode'])
      if options['mode'] != 'file' && (options['content'].blank? || options['file_name'].blank?)
        errors.add(:base, 'Set both content and file_name for text or Base64.')
      end
      days = options['keep_for_days'].to_s
      unless days.include?('{{') || (days.match?(/\A[0-9]+\z/) && days.to_i.between?(1, 365))
        errors.add(:base, 'Set keep_for_days to a whole number from 1 to 365.')
      end
      errors.add(:base, 'Choose true or false for direct_download.') if boolify(options['direct_download']).nil?
    end

    def working?
      received_event_without_error?
    end

    def receive(events)
      events.each do |event|
        create_event payload: share_event(event)
      rescue FileFerry::Error => e
        error(e.message)
      rescue StandardError
        # Provider and source exceptions may include credentials or private file names.
        error('Could not share the file. Check the input and FileFerry connection.')
      end
    end

    private

    def share_event(event)
      client = fileferry
      password = fileferry_credential('password_credential') if options['password_credential'].present?
      fields = interpolated(event)
      io = input_io(event, fields)
      name = fields['file_name'].presence
      name ||= File.basename(event.payload.dig('file_pointer', 'file')) if options['mode'] == 'file'
      client.share(io, file_name: name, days: fields['keep_for_days'], password: password,
                   logo_url: fields['logo_url'], direct_download: boolify(fields['direct_download']))
    ensure
      io&.close
    end

    def input_io(event, fields)
      case options['mode']
      when 'file'
        unless event.user_id == user_id && respond_to?(:valid_file_pointer_signature?, true) &&
               has_file_pointer?(event) && valid_file_pointer_signature?(event.payload['file_pointer'])
          raise FileFerry::Error, 'A signed Huginn file pointer from this account is required.'
        end
        io = get_io(event)
        raise FileFerry::Error, 'The source agent could not open the file.' unless io

        io
      when 'text'
        StringIO.new(fields['content'].to_s.encode('UTF-8').b)
      when 'base64'
        StringIO.new(Base64.strict_decode64(fields['content'].to_s.gsub(/\s/, '')))
      else
        raise FileFerry::Error, 'Unsupported FileFerry input mode.'
      end
    rescue ArgumentError
      raise FileFerry::Error, 'Invalid file content. Check the selected encoding.'
    end
  end
end
