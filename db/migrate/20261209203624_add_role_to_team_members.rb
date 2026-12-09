class AddRoleToTeamMembers < ActiveRecord::Migration[8.0]
  def change
    add_column :team_members, :role, :integer, default: 0, null: false
  end
end
