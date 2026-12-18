class Line::MiniAppScanService
  pattr_initialize [:contact_inbox!, :team, :assignee_id, :scan_id!, :scanned_assignee_id, :scanned_team_id]

  def perform
    contact_inbox.with_lock do
      conversation = existing_conversation
      conversation ? process_existing(conversation) : notify_and_return(create_conversation, repeated: false)
    end
  end

  private

  def existing_conversation
    conversations = contact_inbox.conversations
    return conversations.last if contact_inbox.inbox.lock_to_single_conversation?

    conversations.where.not(status: :resolved).last || conversations.last
  end

  def create_conversation
    assignee = eligible_assignee(team)
    contact_inbox.conversations.create!(
      line_scan_assignment: true,
      account: contact_inbox.inbox.account, inbox: contact_inbox.inbox, contact: contact_inbox.contact,
      team: team, assignee: assignee, additional_attributes: scan_attributes(assignee)
    )
  end

  def process_existing(conversation)
    conversation.with_lock do
      initial_scan = conversation.additional_attributes[Conversation::LINE_MINI_APP_SCAN_KEY]
      return result(conversation, repeated: false) if initial_scan == scan_id

      if pristine_conversation?(conversation, initial_scan)
        route_existing(conversation)
        return notify_and_return(conversation, repeated: false)
      end

      if (assignee = waiting_team_assignee(conversation))
        attributes = scan_attributes(assignee, initial_scan: initial_scan)
        conversation.update!(line_scan_assignment: true, assignee: assignee,
                             additional_attributes: conversation.additional_attributes.merge(attributes))
        return notify_and_return(conversation, repeated: true, assigned_from_waiting: true)
      end

      record_existing_assignment(conversation) unless initial_scan
      notify_and_return(conversation, repeated: true)
    end
  end

  def waiting_team_assignee(conversation)
    return if assignee_id.blank? || !waiting_for_team_assignment?(conversation)
    return if Line::MiniAppScanAlert.recorded?(conversation, scan_id)

    eligible_assignee(conversation.team)
  end

  def waiting_for_team_assignment?(conversation)
    conversation.team_id.present? && conversation.line_mini_app_manual_assignment? &&
      conversation.assigned_entity.nil? && !conversation.resolved?
  end

  def pristine_conversation?(conversation, initial_scan)
    !initial_scan && conversation.assigned_entity.nil?
  end

  def route_existing(conversation)
    destination = team || conversation.team
    assignee = eligible_assignee(destination)
    conversation.update!(
      line_scan_assignment: true, team: destination, assignee: assignee,
      additional_attributes: conversation.additional_attributes.merge(scan_attributes(assignee))
    )
  end

  def record_existing_assignment(conversation)
    # Keep subsequent LINE messages in the same thread, including a previously resolved one.
    attributes = scan_attributes(conversation.assignee, initial_scan: 'existing')
    conversation.update!(additional_attributes: conversation.additional_attributes.merge(attributes))
  end

  def scan_attributes(assignee, initial_scan: scan_id)
    {
      Conversation::LINE_MINI_APP_SCAN_KEY => initial_scan,
      Conversation::LINE_MINI_APP_MANUAL_ASSIGNMENT_KEY => assignee.nil?
    }
  end

  def eligible_assignee(destination)
    return if assignee_id.blank?

    inbox = contact_inbox.inbox
    agents = inbox.account.agents.where(id: inbox.inbox_members.select(:user_id)).where.not(confirmed_at: nil)
    agents = agents.where(id: inbox.account.account_users.where(accepts_conversations: true).select(:user_id))
    assignable_agents(agents, destination).find_by(id: assignee_id)
  end

  def assignable_agents(agents, destination)
    return agents.where(id: destination.team_members.member.select(:user_id)) if destination

    supervisors = TeamMember.supervisor.where(team_id: contact_inbox.inbox.account.teams.select(:id)).select(:user_id)
    agents.where.not(id: supervisors)
  end

  def notify_and_return(conversation, repeated:, assigned_from_waiting: false)
    Line::MiniAppScanAlert.new(
      conversation: conversation, scan_id: scan_id, repeated: repeated, assigned_from_waiting: assigned_from_waiting,
      scanned_assignee_id: scanned_assignee_id || assignee_id, scanned_team_id: scanned_team_id || team&.id
    ).perform
    result(conversation, repeated: repeated)
  end

  def result(conversation, repeated:)
    {
      # The DB assigns display_id before our outer contact lock commits and runs after_create_commit.
      conversation_id: conversation.display_id || Conversation.where(id: conversation.id).pick(:display_id),
      adviser_name: conversation.assignee&.name,
      adviser_avatar_url: conversation.assignee&.avatar_url.presence,
      team_name: conversation.team&.display_name,
      repeated: repeated
    }
  end
end
