class AddReadAccessToConversationParticipants < ActiveRecord::Migration[8.0]
  def change
    add_column :conversation_participants, :read_access, :boolean, default: false, null: false
  end
end
