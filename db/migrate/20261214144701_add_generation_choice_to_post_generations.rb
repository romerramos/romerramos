class AddGenerationChoiceToPostGenerations < ActiveRecord::Migration[8.1]
  def change
    add_column :post_generations, :generation_provider, :string
    add_column :post_generations, :generation_effort, :string
  end
end
