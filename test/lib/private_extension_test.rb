require "test_helper"

class PrivateExtensionTest < ActiveSupport::TestCase
  teardown { PrivateExtension.load }

  test "hooks return nil when there is no extension" do
    PrivateExtension.load("/nonexistent")

    assert_nil PrivateExtension.call(:greet, name: "Orpheus")
  end

  test "hooks reach the loaded extension and ignore ones it does not define" do
    load_extension("module HackatimeSecrets; def self.greet(name:) = \"Hi #{'#{name}'}\"; end")

    assert_equal "Hi Orpheus", PrivateExtension.call(:greet, name: "Orpheus")
    assert_nil PrivateExtension.call(:other)
  end

  test "an extension that fails to load is left out completely" do
    [ "def broken(", "require 'missing_library'", "raise 'boom'" ].each do |failure|
      load_extension("module HackatimeSecrets; def self.greet = 'Hi'; end\n#{failure}")

      assert_nil PrivateExtension.call(:greet), failure
    end
  end

  test "a hook that raises returns nil" do
    [ "raise 'boom'", "require 'missing_library'" ].each do |failure|
      load_extension("module HackatimeSecrets; def self.greet = (#{failure}); end")

      assert_nil PrivateExtension.call(:greet), failure
    end
  end

  private

  def load_extension(source)
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "init.rb"), source)
      PrivateExtension.load(directory)
    end
  end
end
