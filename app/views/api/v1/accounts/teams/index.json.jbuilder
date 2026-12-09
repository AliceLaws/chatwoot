supervised_team_ids = if Current.user.is_a?(User) && Conversations::AssignedAccess.enabled?(Current.account)
                        Conversations::AssignedAccess.supervised_team_ids(Current.account, Current.user).pluck(:team_id).to_set
                      end
json.array! @teams do |team|
  json.partial! 'api/v1/models/team', formats: [:json], resource: team
  json.current_user_supervises supervised_team_ids.include?(team.id) if supervised_team_ids
end
