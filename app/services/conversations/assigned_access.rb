class Conversations::AssignedAccess
  def self.enabled?(account)
    account&.feature_enabled?('assigned_conversation_access') && !ChatwootApp.enterprise?
  end

  def self.allowed?(conversation, user, permission: :show?)
    return false if conversation.blank?

    account = conversation.account
    account_user = account.account_users.find_by(user_id: user.id)
    return false if account_user.blank?

    ConversationPolicy.new({ user: user, account: account, account_user: account_user }, conversation).public_send(permission)
  end

  def self.supervised_team_ids(account, user)
    TeamMember.supervisor.where(user_id: user.id, team_id: account.teams.select(:id)).select(:team_id)
  end

  def self.agent_tokens(conversation, include_read_only:)
    inbox_agents = conversation.account.agents.where(id: conversation.inbox.inbox_members.select(:user_id))
    recipients = inbox_agents.where(id: conversation.assignee_id)
    return recipients.pluck(:pubsub_token) unless include_read_only

    participants = conversation.conversation_participants.with_read_access.select(:user_id)
    supervisors = TeamMember.supervisor.where(team_id: conversation.team_id).select(:user_id)
    recipients = recipients.or(inbox_agents.where(id: participants)).or(inbox_agents.where(id: supervisors))
    recipients.pluck(:pubsub_token)
  end

  def self.recipient_tokens(conversation, include_read_only: true)
    agent_tokens(conversation, include_read_only: include_read_only) + conversation.account.administrators.pluck(:pubsub_token)
  end
end
