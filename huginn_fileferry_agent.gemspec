Gem::Specification.new do |spec|
  spec.name = 'huginn_fileferry_agent'
  spec.version = '1.0.0'
  spec.authors = ['Mikando']
  spec.summary = 'Share files through expiring FileFerry links and check credits in Huginn.'
  spec.description = 'Huginn agents for sharing signed file pointers, UTF-8 text and Base64 content through FileFerry and monitoring storage and download balances.'
  spec.homepage = 'https://github.com/mikando/huginn_fileferry_agent'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.4'
  spec.files = Dir['lib/**/*.rb', 'examples/*.json', 'README.md', 'LICENSE']
  spec.metadata = {
    'source_code_uri' => spec.homepage,
    'bug_tracker_uri' => "#{spec.homepage}/issues",
    'rubygems_mfa_required' => 'true'
  }

  spec.add_dependency 'huginn_agent', '~> 0.6', '>= 0.6.4'
end
