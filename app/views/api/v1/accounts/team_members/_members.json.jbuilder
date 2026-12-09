supervisor_ids = @team.team_members.supervisor.pluck(:user_id).to_set
json.array! @team_members do |user|
  json.partial! 'api/v1/models/agent', formats: [:json], resource: user
  json.team_role supervisor_ids.include?(user.id) ? 'supervisor' : 'member'
end
