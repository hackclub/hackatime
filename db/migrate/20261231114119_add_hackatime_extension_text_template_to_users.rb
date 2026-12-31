class AddHackatimeExtensionTextTemplateToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :hackatime_extension_text_template, :string
  end
end
