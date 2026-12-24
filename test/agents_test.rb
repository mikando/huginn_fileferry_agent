# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'

# Replace only the HTTP transport in this isolated test process. Agent loading,
# credentials, Liquid rendering, event storage and scenario import use Huginn.
module FileFerryTestTransport
  def request(req, ...)
    Thread.current.fetch(:fileferry_mock).call(self, req)
  end
end
Net::HTTP.prepend(FileFerryTestTransport)

class FileFerryTest < Minitest::Test
  GATEWAY = 'gateway.ephemeral-files.appcache.net'
  SATELLITE = 'eu1.ephemeral-files.appcache.net'
  BASE = "https://#{SATELLITE}/v1/files"
  LINK = "#{BASE}/download?id=report"
  TOKEN = 'test-upload-token'
  PASSWORD = 'test-password'
  RESPONSE = Struct.new(:code, :body)

  def setup
    @user = User.new(username: "tester#{SecureRandom.hex(5)}", email: "#{SecureRandom.hex(6)}@example.org",
                     password: SecureRandom.hex(20))
    @user.requires_no_invitation_code!
    @user.save!
    @user.user_credentials.create!(credential_name: 'fileferry_upload_token', credential_value: TOKEN)
    @user.user_credentials.create!(credential_name: 'file_password', credential_value: PASSWORD)
    @body = ''.b
    @calls = []
    @ticket = {
      'objectId' => 'report', 'satelliteToken' => 'temporary',
      'satelliteUriToUploadParts' => "#{BASE}/part",
      'satelliteUriToCalculateHash' => "#{BASE}/hash",
      'satelliteUriToFinishUpload' => "#{BASE}/finish"
    }
    Thread.current[:fileferry_mock] = method(:respond_to_request)
  end

  def teardown
    Thread.current[:fileferry_mock] = nil
  end

  def respond_to_request(http, req)
    assert http.use_ssl?
    operation = req.path.delete_prefix('/v1/files/')
    @calls << operation
    gateway = %w[quota reserve].include?(operation)
    assert_equal gateway ? GATEWAY : SATELLITE, http.address
    assert_equal gateway ? TOKEN : 'temporary', req['X-Api-Key']
    assert_equal operation == 'quota' ? 'GET' : 'POST', req.method
    return @failure if @failure

    data = JSON.parse(req.body) if req.body
    assert_equal 'report', data['objectId'] unless gateway
    result = case operation
             when 'quota'
               { remainingStorageByteDays: 1024, remainingBandwidthBytes: 0, hidden: TOKEN }
             when 'reserve'
               @reservation = data
               @ticket
             when 'part'
               assert_equal @body.bytesize, data.fetch('offset')
               @body << Base64.strict_decode64(data.fetch('data'))
               {}
             when 'hash'
               { hash: @digest || Digest::SHA256.hexdigest(@body) }
             when 'finish'
               { downloadUri: @link || LINK }
             else
               flunk 'Unexpected FileFerry request'
             end
    RESPONSE.new('200', JSON.generate(result.merge(success: true)))
  end

  def test_import_and_run_credit_report
    assert_includes Agent.types, Agents::FileFerryShareFileAgent
    assert_includes Agent.types, Agents::FileFerryGetCreditsAgent
    assert_equal '1.0.0', Gem.loaded_specs.fetch('huginn_fileferry_agent').version.to_s
    importer = ScenarioImport.new
    importer.set_user(@user)
    importer.data = File.read('/plugin/examples/credit-report.json')
    assert importer.valid?, importer.errors.full_messages.inspect
    assert importer.import, importer.errors.full_messages.inspect
    credits = @user.agents.find_by!(type: 'Agents::FileFerryGetCreditsAgent')
    assert_equal 'never', credits.schedule
    share = credits.receivers.first
    message = share.receivers.first
    AgentCheckJob.perform_now(credits.id)
    assert_equal({ 'remainingStorageByteDays' => 1024, 'remainingBandwidthBytes' => 0 }, credits.events.first.payload)
    AgentReceiveJob.perform_now(share.id, [credits.events.first.id])
    report = "storage_byte_days,download_bytes\r\n1024,0\r\n"
    assert_equal report, @body
    assert_equal({ 'fileName' => 'fileferry-credits.csv', 'length' => report.bytesize,
                   'daysToExpire' => 1, 'whiteLabelId' => 'FileFerry' }, @reservation)
    AgentReceiveJob.perform_now(message.id, [share.events.first.id])
    assert_equal "Download fileferry-credits.csv within one day: #{LINK}", message.events.first.payload['message']
    assert_equal %w[quota reserve part hash finish], @calls
  end

  def make_agent(options = {})
    agent = Agents::FileFerryShareFileAgent.new(user: @user, name: 'Share')
    agent.options = agent.default_options.merge('mode' => 'text', 'file_name' => 'report.csv').merge(options)
    agent.save!
    agent
  end

  def event(payload)
    @source ||= Agents::ManualEventAgent.create!(user: @user, name: 'Input')
    @source.create_event(payload: payload)
  end

  def test_binary_options_and_output
    agent = make_agent('mode' => 'base64', 'keep_for_days' => '{{ days }}', 'direct_download' => 'true',
                       'logo_url' => 'https://example.org/logo.svg', 'password_credential' => 'file_password')
    agent.receive([event('content' => 'AAH/', 'days' => 365)])
    assert_equal "\x00\x01\xFF".b, @body
    assert_equal PASSWORD, @reservation['password']
    assert_equal 'https://example.org/logo.svg', @reservation['logoUri']
    refute @reservation.key?('whiteLabelId')
    assert_equal({ 'downloadUrl' => LINK, 'fileName' => 'report.csv', 'fileSize' => 3, 'keepForDays' => 365 },
                 agent.events.first.payload)
  end

  def test_signed_local_file_streams_in_parts
    agent = make_agent('mode' => 'file', 'file_name' => '')
    contents = 'a' * (FileFerry::Client::PART_SIZE + 1)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'data.bin')
      File.binwrite(path, contents)
      # Scope local-file access to this single test in the offline container.
      old = ENV['ENABLE_INSECURE_AGENTS']
      begin
        ENV['ENABLE_INSECURE_AGENTS'] = 'true'
        source = Agents::LocalFileAgent.new(user: @user, name: 'Local test data')
        source.options = source.default_options.merge('path' => path, 'watch' => false)
        source.save!
        source.check
        AgentReceiveJob.perform_now(agent.id, [source.events.first.id])
      ensure
        ENV['ENABLE_INSECURE_AGENTS'] = old
      end
    end
    assert_equal contents.bytesize, @body.bytesize
    assert_equal 'data.bin', @reservation['fileName']
    assert_equal %w[reserve part part hash finish], @calls
  end

  def test_tampered_pointer_never_opens_the_file
    agent = make_agent('mode' => 'file')
    input = event(agent.get_file_pointer('report.csv'))
    input.payload['file_pointer']['file'] = 'different.csv'
    agent.define_singleton_method(:get_io) { |_| raise Minitest::Assertion, 'Unexpected read' }
    agent.receive([input])
    assert_empty @calls
    assert_match(/signed/, agent.logs.first.message)
  end

  def test_missing_password_does_not_create_an_unprotected_link
    make_agent('password_credential' => 'missing').receive([event('content' => 'report')])
    assert_empty @calls
  end

  def test_bad_inputs_are_rejected_before_reservation
    client = FileFerry::Client.new(TOKEN)
    [{ days: 0 }, { days: '1.5' }, { days: 366 }, { password: TOKEN },
     { file_name: '../report' }, { logo_url: 'http://example.org/logo.png' }].each do |options|
      assert_raises(FileFerry::Error) { client.share(StringIO.new('data'), **{ file_name: 'report' }.merge(options)) }
    end
    make_agent('mode' => 'base64').receive([event('content' => '%%%')])
    assert_empty @calls
  end

  def test_mismatched_destination_is_rejected
    @ticket['satelliteUriToUploadParts'] = 'https://example.org/v1/files/part'
    make_agent.receive([event('content' => 'data')])
    assert_equal ['reserve'], @calls
  end

  def test_failed_hash_stops_before_finish
    @digest = 'wrong'
    agent = make_agent
    agent.receive([event('content' => 'data')])
    assert_equal %w[reserve part hash], @calls
    assert_empty agent.events
  end

  def test_utf8_and_recovery_after_an_invalid_event
    agent = make_agent('file_name' => '{{ name }}', 'keep_for_days' => '{{ days }}')
    agent.receive([event('name' => 'bad.txt', 'content' => 'ignored', 'days' => '0'),
                   event('name' => 'satış.txt', 'content' => 'İstanbul', 'days' => '2')])
    assert_equal 'İstanbul'.b, @body
    assert_equal 'İstanbul'.bytesize, @reservation['length']
    assert_equal 'satış.txt', agent.events.first.payload['fileName']
    assert_equal 1, agent.events.count
    assert_equal 1, agent.logs.count
  end

  def test_quota_rejects_malformed_or_negative_balances
    client = FileFerry::Client.new(TOKEN)
    ['{', '{"success":false}', '{"success":true,"remainingBandwidthBytes":0,"remainingStorageByteDays":-1}'].each do |body|
      @failure = RESPONSE.new('200', body)
      assert_raises(FileFerry::Error) { client.credits }
    end
  end

  def test_credential_cannot_be_selected_by_an_event
    agent = make_agent('upload_credential' => '{{ name }}')
    agent.receive([event('name' => 'fileferry_upload_token', 'content' => 'test')])
    assert_empty @calls
    assert_empty agent.events
  end

  def test_unexpected_download_link_is_not_forwarded
    @link = 'https://example.org/not-fileferry'
    agent = make_agent
    agent.receive([event('content' => 'report')])
    assert_empty agent.events
    assert_match(/Unexpected FileFerry download URL/, agent.logs.first.message)
  end

  def test_no_secrets_in_errors_and_no_redirects
    agent = make_agent
    [302, 401, 402, 403, 413, 429, 500].each do |status|
      @failure = RESPONSE.new(status.to_s, "#{TOKEN} #{PASSWORD}")
      agent.receive([event('content' => 'text')])
    end
    assert_equal ['reserve'] * 7, @calls
    assert_equal 7, agent.logs.count
    refute_match(/#{TOKEN}|#{PASSWORD}/, agent.logs.pluck(:message).join)
    assert_empty agent.events
  end
end
