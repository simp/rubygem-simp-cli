# frozen_string_literal: true

require 'simp/cli/errors'
require 'highline/import'
require 'simp/cli/colorize_strings'

module Simp; end
class Simp::Cli; end

module Simp::Cli::ExecUtils
  # Execute a command in a child process, log failure and return
  # a hash with the command status, stdout, stderr and exit code.
  #
  # +command+:  Command to be executed
  #
  # +ignore_failure+:  Whether to ignore failures.  When true and
  #   and the command fails, does not log the failure and returns
  #   a hash with :status = true
  #
  # +logger+:  Optional Simp::Cli::Logging::Logger object. When not
  #    set, logging is suppressed.
  #
  def self.run_command(command, ignore_failure = false, logger = nil)
    logger&.debug("Executing: #{command}")
    # We noticed inconsistent behavior when spawning commands
    # with pipes, particularly a pipe to 'xargs'. Rejecting pipes
    # for now, but we may need to re-evaluate in the future.
    raise Simp::Cli::InvalidSpawnError, command if command.include? '|'

    require 'open3'
    stdout, stderr, ps = Open3.capture3(command)

    return { :status => true, :stdout => stdout, :stderr => stderr, :exitstatus => ps.exitstatus } if ignore_failure

    if ps.success?
      { :status => true, :stdout => stdout, :stderr => stderr, :exitstatus => ps.exitstatus }
    else
      logger&.error("\n[#{command}] failed with exit status #{ps.exitstatus}:".red)
      stderr.split("\n").each do |line|
        logger&.error(((' ' * 2) + line).red)
      end
      { :status => false, :stdout => stdout, :stderr => stderr, :exitstatus => ps.exitstatus }
    end
  end

  # Execute a command in a child process, log failure and return
  # whether the command succeeded
  #
  # +command+:  Command to be executed
  #
  # +ignore_failure+:  Whether to ignore failures.  When true and
  #   the command fails, does not log the failure and returns true.
  #
  # +logger+:  Optional Simp::Cli::Logging::Logger object.
  #    When not set, logging is suppressed.
  def self.execute(command, ignore_failure = false, logger = nil)
    run_command(command, ignore_failure, logger)[:status]
  end
end
