# frozen_string_literal: true

require 'simp/cli/exec_utils'

require 'yaml'
require 'tmpdir'

module Simp; end
class Simp::Cli; end

module Simp::Cli::ApplyUtils
  # Apply a Puppet manifest in an environment via a spawned process
  #
  # @param manifest Contents of the manifest to be applied
  # @param opts Options
  #  * :env   - Puppet environment to which manifest will be applied.
  #             Defaults to 'production' when unspecified.
  #  * :group - Group to run Puppet apply as.  When specified, puppet apply
  #             is wrapped within 'sg <group>'.
  #  * :fail  - Whether to raise an exception upon manifest failure.
  #             Defaults to true when unspecified
  #  * :fail_filter - Error message to search for in the stderr output of a
  #             failed apply and then use as the (simplified) failure message
  #             if found. Only applies when :fail is true. Useful when a
  #             manifest has logic to detect and report a specific failure.
  #  * :puppet_config - Hash of Puppet configuration to set for the
  #            command.  Defaults to {}.
  #  * :detailed_exitcodes - Whether to run puppet apply with
  #            --detailed-exitcodes, so that a resource failure fails the
  #            apply.  Exit codes 0 (no changes) and 2 (changes) count as
  #            success.  Defaults to false.
  #  * :env_vars - Hash of environment variables to set for the command.
  #            Defaults to {}.
  #  * :title - Brief description of operation. Used in the exception
  #             message when apply fails and :fail is true.
  #             Defaults to 'puppet apply' when unspecified.
  #
  # @param logger Optional Simp::Cli::Logging::Logger object. When not
  #    set, logging is suppressed.
  #
  # @raise Simp::Cli::ProcessingError if manifest apply fails and :fail is true
  #
  def self.apply_manifest_with_spawn(manifest, opts = {}, logger = nil)
    options = opts.dup
    options[:env]           = 'production'   unless options.key?(:env)
    options[:fail]          = true           unless options.key?(:fail)
    options[:puppet_config] = {}             unless options.key?(:puppet_config)
    options[:title]         = 'puppet apply' unless options.key?(:title)

    result = nil
    cmd = nil
    Dir.mktmpdir(File.basename(__FILE__)) do |dir|
      logger&.debug("Creating manifest file for #{options[:title]} with " \
                    "content:\n\n#{manifest}\n")

      manifest_file = File.join(dir, 'apply_manifest.pp')
      File.open(manifest_file, 'w') { |file| file.puts manifest }
      puppet_apply = [
        options.fetch(:env_vars, {}).map { |var, value| "#{var}=#{value}" },
        'puppet apply',
        '--color=false',
        ('--detailed-exitcodes' if options[:detailed_exitcodes]),
        "--environment=#{options[:env]}",
        options[:puppet_config].map { |cfg, value| "--#{cfg}=#{value}" }.join(' '),
        manifest_file,
      ].flatten.compact.join(' ')

      cmd = nil
      cmd = if options[:group]
              "sg #{options[:group]} -c '#{puppet_apply}'"
            else
              puppet_apply
            end

      # We need to defer handling of error logging to the caller, so don't pass
      # logger into run_command().  Since we are not using the logger in
      # run_command(), we will have to duplicate the command debug logging here.
      logger&.debug("Executing: #{cmd}")
      result = Simp::Cli::ExecUtils.run_command(cmd)
      result[:status] = [0, 2].include?(result[:exitstatus]) if options[:detailed_exitcodes]
    end

    if logger
      logger.debug(">>> stdout:\n#{result[:stdout]}")
      logger.debug(">>> stderr:\n#{result[:stderr]}")
    end

    if !result[:status] && options[:fail]
      err_msg = nil
      if options.key?(:fail_filter) &&
         result[:stderr].include?(options[:fail_filter])
        err_msg = options[:fail_filter]
      else
        stderr = result[:stderr].split("\n")
        stderr.delete_if { |line| line.match(%r{^\s*Error}).nil? }
        stderr.map! { |line| "    #{line}" }
        err_msg = "#{options[:title]} failed:\n#{stderr.join("\n")}"
      end

      raise Simp::Cli::ProcessingError, err_msg
    end

    result
  end

  # TODO
  #   def self.apply_manifest_with_pal(manifest, ..., logger = nil)
  #   end

  # Load YAML from a temporary file and return the resulting Hash
  #
  # Useful for gathering results persisted to a temporary YAML file
  # during a 'puppet apply' operation.
  #
  # @param file Name of temporary file to load
  # @param id identifier to print in messages in lieu of meaningless
  #   temporary filename
  # @param logger Optional Simp::Cli::Logging::Logger object. When not
  #    set, logging is suppressed.
  #
  # @return Hash representation of YAML
  # @raise Simp::Cli::ProcessingError if file cannot be read or parsed
  #
  def self.load_yaml(file, id, logger = nil)
    yaml = nil
    content = nil
    begin
      logger&.debug("Loading #{id} YAML from file")
      content = File.read(file)
      logger&.debug("Content:\n#{content}")
      yaml = YAML.load(content)
    rescue Exception => e
      err_msg = "Failed to load #{id} YAML:\n"
      err_msg += "<<< YAML Content:\n#{content}\n" unless content.nil?
      err_msg += "<<< Error: #{e}"
      raise Simp::Cli::ProcessingError, err_msg
    end

    yaml
  end
end
