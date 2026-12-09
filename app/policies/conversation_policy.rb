class ConversationPolicy < ApplicationPolicy
  def index?
    true
  end

  def destroy?
    administrator?
  end

  def show?
    administrator? || agent_bot? || agent_can_view_conversation?
  end

  def update?
    return show? unless Conversations::AssignedAccess.enabled?(account) && account_user&.agent?

    assigned_to_user? && inbox_access?
  end

  def take_over?
    Conversations::AssignedAccess.enabled?(account) && account_user&.agent? && inbox_access? && supervises_team?
  end

  def manage_assignment?
    update? || take_over?
  end

  private

  def agent_can_view_conversation?
    return account_user&.agent? && inbox_access? && assigned_access_reader? if Conversations::AssignedAccess.enabled?(account)

    inbox_access? || team_access?
  end

  def assigned_access_reader?
    assigned_to_user? || supervises_team? || record.conversation_participants.with_read_access.exists?(user_id: user.id)
  end

  def supervises_team?
    record.team_id.present? && Conversations::AssignedAccess.supervised_team_ids(account, user).exists?(team_id: record.team_id)
  end

  def administrator?
    account_user&.administrator?
  end

  def agent_bot?
    user.is_a?(AgentBot)
  end

  def inbox_access?
    user.inboxes.where(account_id: account&.id).exists?(id: record.inbox_id)
  end

  def team_access?
    return false if record.team_id.blank?

    user.teams.where(account_id: account&.id).exists?(id: record.team_id)
  end

  def assigned_to_user?
    record.assignee_id == user.id
  end

  def participant?
    record.conversation_participants.exists?(user_id: user.id)
  end
end

ConversationPolicy.prepend_mod_with('ConversationPolicy')
