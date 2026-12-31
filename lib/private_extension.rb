# Runs optional code from the private hackclub/hackatime-secrets repository.
# bin/docker-entrypoint downloads it to tmp/hackatime-secrets, which Git and
# Docker both ignore. Hackatime must behave normally when it is missing or broken.
#
# Its init.rb defines HackatimeSecrets, whose public methods are the hooks.
module PrivateExtension
  extend ErrorReporting

  DIRECTORY = Rails.root.join("tmp/hackatime-secrets")

  class << self
    def load(directory = DIRECTORY)
      unload
      entrypoint = File.join(directory, "init.rb")
      Kernel.load(entrypoint) if File.exist?(entrypoint)
    rescue StandardError, ScriptError => e
      unload
      report_error(e, message: "Could not load the private extension")
    end

    # Returns nil when the extension is missing, lacks the hook or fails.
    def call(hook, ...)
      return unless Object.const_defined?(:HackatimeSecrets) && HackatimeSecrets.respond_to?(hook)

      HackatimeSecrets.public_send(hook, ...)
    rescue StandardError, ScriptError => e
      report_error(e, message: "Private extension hook #{hook} failed")
      nil
    end

    private

    def unload
      Object.send(:remove_const, :HackatimeSecrets) if Object.const_defined?(:HackatimeSecrets)
    end
  end
end
