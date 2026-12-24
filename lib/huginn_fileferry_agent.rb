# frozen_string_literal: true

require 'huginn_agent'
require_relative 'huginn_fileferry_agent/client'
require_relative 'huginn_fileferry_agent/credentials'

HuginnAgent.register 'huginn_fileferry_agent/file_ferry_share_file_agent'
HuginnAgent.register 'huginn_fileferry_agent/file_ferry_get_credits_agent'
