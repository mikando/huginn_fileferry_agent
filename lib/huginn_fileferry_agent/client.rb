# frozen_string_literal: true

require 'base64'
require 'digest'
require 'json'
require 'net/http'
require 'uri'

module FileFerry
  class Error < StandardError; end

  class Client
    GATEWAY = 'https://gateway.ephemeral-files.appcache.net/v1/files'
    PART_URL = %r{\A(https://[a-z0-9-]+\.ephemeral-files\.appcache\.net/v1/files)/part\z}
    TOKEN = /\A[A-Za-z0-9_.-]+\z/
    PART_SIZE = 4 * 1024 * 1024
    HTTP_ERRORS = {
      401 => 'Check the FileFerry upload credential.',
      402 => 'Insufficient FileFerry credits.',
      403 => 'FileFerry denied access.',
      413 => 'The file exceeds the upload limit.',
      429 => 'FileFerry rate limit reached. Try again later.'
    }.freeze

    def initialize(token)
      @token = token.to_s.strip
      raise Error, 'Configure a valid FileFerry upload credential.' unless TOKEN.match?(@token)
    end

    def inspect
      '#<FileFerry::Client>'
    end

    def credits
      result = request("#{GATEWAY}/quota", @token)
      %w[remainingStorageByteDays remainingBandwidthBytes].to_h do |name|
        amount = result[name]
        raise Error, 'Invalid FileFerry balance.' unless amount.is_a?(Integer) && amount >= 0

        [name, amount]
      end
    end

    def share(io, file_name:, days: 1, password: nil, logo_url: nil, direct_download: false)
      name = file_name.to_s.strip
      if name.empty? || %w[. ..].include?(name) || name.match?(%r{[[:cntrl:]<>:"/\\|?*]})
        raise Error, 'Provide a file name without a path or reserved characters.'
      end
      unless days.to_s.match?(/\A[0-9]+\z/) && days.to_i.between?(1, 365)
        raise Error, 'Keep for days must be a whole number from 1 to 365.'
      end
      raise Error, 'Choose a direct download option.' unless [true, false].include?(direct_download)

      size = io.size
      raise Error, 'Provide a non-empty file with a known size.' unless size.is_a?(Integer) && size.positive?

      body = { fileName: name, length: size, daysToExpire: days.to_i }
      body[:whiteLabelId] = 'FileFerry' unless direct_download
      unless password.to_s.strip.empty?
        raise Error, 'Use a separate download password.' if password.strip == @token
        body[:password] = password
      end
      body[:logoUri] = validate_logo(logo_url.strip) unless logo_url.to_s.strip.empty?

      base, id, key = upload_target(request("#{GATEWAY}/reserve", @token, body))
      digest = upload_parts(io, size, base, id, key)
      hash = request("#{base}/hash", key, objectId: id)['hash']
      unless hash.is_a?(String) && hash.downcase == digest
        raise Error, 'FileFerry checksum mismatch. The file was not published.'
      end

      link = request("#{base}/finish", key, objectId: id)['downloadUri']
      raise Error, 'Unexpected FileFerry download URL.' unless link == "#{base}/download?id=#{id}"

      { 'downloadUrl' => link, 'fileName' => name, 'fileSize' => size, 'keepForDays' => days.to_i }
    end

    private

    def validate_logo(value)
      uri = URI.parse(value)
      return value if uri.is_a?(URI::HTTPS) && uri.host && !uri.userinfo

      raise Error, 'Provide an HTTPS logo URL without credentials.'
    rescue URI::InvalidURIError
      raise Error, 'Provide an HTTPS logo URL without credentials.'
    end

    # The account credential stays at the gateway. All other requests use one
    # short-lived token and one FileFerry satellite from the reservation.
    def upload_target(ticket)
      base = PART_URL.match(ticket['satelliteUriToUploadParts'].to_s)&.[](1)
      id = ticket['objectId']
      key = ticket['satelliteToken']
      unless base && base != GATEWAY &&
             id.is_a?(String) && TOKEN.match?(id) &&
             key.is_a?(String) && TOKEN.match?(key) && key != @token &&
             ticket['satelliteUriToCalculateHash'] == "#{base}/hash" &&
             ticket['satelliteUriToFinishUpload'] == "#{base}/finish"
        raise Error, 'Invalid FileFerry upload destination.'
      end

      [base, id, key]
    end

    def upload_parts(io, size, base, id, key)
      offset = 0
      digest = Digest::SHA256.new
      while offset < size
        chunk = io.read([PART_SIZE, size - offset].min)
        raise Error, 'File ended early.' if chunk.nil? || chunk.empty?

        digest.update(chunk)
        request("#{base}/part", key, objectId: id, offset: offset, data: Base64.strict_encode64(chunk))
        offset += chunk.bytesize
      end
      raise Error, 'File changed during upload.' unless io.read(1).to_s.empty?

      digest.hexdigest
    end

    def request(url, key, body = nil)
      uri = URI(url)
      req = (body ? Net::HTTP::Post : Net::HTTP::Get).new(uri)
      req['X-Api-Key'] = key
      req['Accept'] = 'application/json'
      if body
        req['Content-Type'] = 'application/json'
        req.body = JSON.generate(body)
      end
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = http.write_timeout = 120
      http.max_retries = 0
      response = http.request(req)
      status = response.code.to_i
      unless status.between?(200, 299)
        raise Error, HTTP_ERRORS.fetch(status, "FileFerry request failed (HTTP #{status}).")
      end

      data = JSON.parse(response.body.to_s)
      raise Error, 'FileFerry did not confirm the operation.' unless data.is_a?(Hash) && data['success'] == true

      data
    rescue JSON::ParserError
      raise Error, 'FileFerry returned invalid JSON.'
    rescue IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError
      raise Error, 'Could not complete the FileFerry request.'
    end
  end
end
