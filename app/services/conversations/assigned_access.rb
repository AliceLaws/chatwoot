class Conversations::AssignedAccess
  def self.enabled?(account)
    account&.feature_enabled?('assigned_conversation_access') && !ChatwootApp.enterprise?
  end

  def self.allowed?(conversation, user)
    return false if conversation.blank?

    account = conversation.account
    account_user = account.account_users.find_by(user_id: user.id)
    account_user.present? && ConversationPolicy.new({ user: user, account: account, account_user: account_user }, conversation).show?
  end

  def self.agent_tokens(conversation)
    return [] if conversation.assignee_id.blank?

    assignee = conversation.inbox.inbox_members.where(user_id: conversation.assignee_id).select(:user_id)
    conversation.account.agents.where(id: assignee).pluck(:pubsub_token)
  end

  def self.recipient_tokens(conversation)
    agent_tokens(conversation) + conversation.account.administrators.pluck(:pubsub_token)
  end
end
