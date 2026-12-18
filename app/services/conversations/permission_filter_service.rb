class Conversations::PermissionFilterService
  attr_reader :conversations, :user, :account

  def initialize(conversations, user, account, plan_hint_selective_filter: false)
    @conversations = conversations
    @user = user
    @account = account
    @plan_hint_selective_filter = plan_hint_selective_filter
  end

  def perform
    return conversations if user_role == 'administrator'

    accessible_conversations
  end

  def perform_for_update
    return perform unless Conversations::AssignedAccess.enabled?(account)
    return conversations if user_role == 'administrator'

    accessible_conversations(include_read_only: false)
  end

  def perform_for_supervision
    return conversations.none unless Conversations::AssignedAccess.enabled?(account) && user_role == 'agent'

    supervised_conversations(conversations.where(inbox: user.inboxes.where(account_id: account.id)))
  end

  private

  def accessible_conversations(include_read_only: true)
    return hinted_accessible_conversations if @plan_hint_selective_filter && !Conversations::AssignedAccess.enabled?(account)

    scope = conversations.where(inbox: user.inboxes.where(account_id: account.id))
    return scope unless Conversations::AssignedAccess.enabled?(account)
    return scope.none unless user_role == 'agent'

    return scope.assigned_to(user) unless include_read_only

    readable_conversations(scope)
  end

  def readable_conversations(scope)
    participants = ConversationParticipant.with_read_access.where(account_id: account.id, user_id: user.id).select(:conversation_id)
    scope.assigned_to(user).or(supervised_conversations(scope)).or(scope.where(id: participants))
  end

  def supervised_conversations(scope)
    scope.where(team_id: Conversations::AssignedAccess.supervised_team_ids(account, user))
  end

  # Same rows as accessible_conversations. `inbox_id + 0` keeps the planner from
  # driving the query through an inbox scan, which it grossly misestimates when a
  # highly selective filter (e.g. labels) is present on large accounts (CW-7787).
  def hinted_accessible_conversations
    conversations.where(
      '(conversations.inbox_id + 0) IN (
        SELECT inbox_members.inbox_id FROM inbox_members
        INNER JOIN inboxes ON inboxes.id = inbox_members.inbox_id
        WHERE inbox_members.user_id = :user_id AND inboxes.account_id = :account_id
      )',
      user_id: user.id, account_id: account.id
    )
  end

  def account_user
    AccountUser.find_by(account_id: account.id, user_id: user.id)
  end

  def user_role
    account_user&.role
  end
end

Conversations::PermissionFilterService.prepend_mod_with('Conversations::PermissionFilterService')
