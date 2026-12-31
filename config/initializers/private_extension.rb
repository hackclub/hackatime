# Runs again after each code reload in development.
Rails.application.config.to_prepare { PrivateExtension.load }
